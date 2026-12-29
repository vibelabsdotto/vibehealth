import { type Context, Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { compress } from "hono/compress";
import { cors } from "hono/cors";
import { secureHeaders } from "hono/secure-headers";
import { z } from "zod";
import { createAuth, createLimiter, type Grant, isAllowedRedirect, isRegistrable, Refusal } from "./auth.ts";
import type { Store } from "./database.ts";
import { handleMcp } from "./mcp.ts";
import { authorizePage, homePage, problemPage } from "./pages.ts";
import { uploadSchema } from "./schema.ts";

export type Options = { publicUrl: string; setupCode?: string; appleAudience: string; appleKeys?: Parameters<typeof createAuth>[1]["appleKeys"]; patience?: number };

export function createApp(store: Store, options: Options) {
  const auth = createAuth(store, options);
  const origin = options.publicUrl.replace(/\/$/, "");
  const attempts = createLimiter(20, 600);
  const registrations = createLimiter(60, 3600);
  const app = new Hono<{ Variables: { grant: Grant } }>();

  const address = (c: Context) => c.req.header("cf-connecting-ip") ?? c.req.header("x-forwarded-for")?.split(",").at(-1)?.trim() ?? "local";
  const limit = (c: Context, limiter = attempts) => {
    if (!limiter(address(c))) throw new Refusal(429, "Zu viele Versuche. Warte ein paar Minuten.", "slow_down");
  };

  app.onError((error, c) => {
    if (error instanceof Refusal) return c.json({ error: error.message, code: error.code }, error.status);
    if (error instanceof z.ZodError || error instanceof SyntaxError) return c.json({ error: "Diese Anfrage versteht der Server nicht.", code: "invalid_request" }, 400);
    // Never log bodies or parameters, they may hold health data.
    console.error(`${c.req.method} ${c.req.path}: ${error.name}`);
    return c.json({ error: "Auf dem Server ist etwas schiefgegangen.", code: "server_error" }, 500);
  });
  app.notFound((c) => c.json({ error: "Nicht gefunden." }, 404));

  app.use(secureHeaders({ referrerPolicy: "no-referrer", xFrameOptions: "DENY" }));
  app.use(async (c, next) => {
    await next();
    c.header("Cache-Control", "no-store");
  });
  app.use(bodyLimit({ maxSize: 8 * 1024 * 1024 }));

  app.get("/health", (c) => c.json({ ok: Boolean(store.span()) }));
  app.get("/", (c) => html(c, homePage()));

  const html = (c: Context, body: string, status: 200 | 400 | 401 | 429 = 200, formTarget = "") => {
    c.header("Content-Security-Policy", `default-src 'none'; style-src 'unsafe-inline'; form-action 'self' ${formTarget}; frame-ancestors 'none'; base-uri 'none'`);
    return c.html(body, status);
  };

  // --- App

  const device = z.string().max(80).default("iPhone");
  app.post("/api/session/apple", async (c) => {
    limit(c);
    const body = z.object({ identityToken: z.string().max(5000), device }).parse(await c.req.json());
    return c.json({ token: await auth.signInWithApple(body.identityToken, body.device) });
  });
  app.post("/api/session/code", async (c) => {
    limit(c);
    const body = z.object({ code: z.string().max(200), device }).parse(await c.req.json());
    return c.json({ token: auth.signInWithCode(body.code, body.device) });
  });

  app.use("/api/*", compress());
  app.use("/api/*", async (c, next) => {
    // An AI client's token must never open the app's own interface.
    const grant = auth.find(c.req.header("authorization"), ["device"]);
    if (!grant) throw new Refusal(401, "Bitte melde dich neu an.");
    c.set("grant", grant);
    await next();
  });

  app.delete("/api/session", (c) => {
    auth.revoke(c.var.grant.id);
    return c.json({});
  });
  app.delete("/api/account", (c) => {
    store.erase();
    return c.json({});
  });
  app.post("/api/sync", async (c) => {
    const upload = uploadSchema.parse(await c.req.json());
    store.save(c.var.grant.id, upload.days, upload.minutes, upload.moods);
    // Both are kept, because a restart empties the log.
    const version = c.req.header("user-agent")?.match(/^VibeHealth\/[\d.]+/)?.[0];
    if (version && version !== store.get("app version")) {
      store.set("app version", version);
      console.log("app version", version);
    }
    const known = store.get("strap diary")?.split("\n") ?? [];
    const news = upload.diary.map((line) => line.replaceAll("\n", " ")).filter((line) => !known.includes(line));
    if (news.length) {
      store.set("strap diary", [...known, ...news].slice(-400).join("\n"));
      for (const line of news) console.log("strap", line);
    }
    if (upload.moodEnabled !== undefined) store.set("moodEnabled", String(upload.moodEnabled));
    if (upload.timeZone && Intl.supportedValuesOf("timeZone").concat("UTC", "GMT").includes(upload.timeZone)) store.set("timeZone", upload.timeZone);
    return c.json({});
  });
  app.post("/api/strap", async (c) => {
    store.addLines(z.object({ lines: z.array(z.string().max(20_000)).max(2000) }).parse(await c.req.json()).lines);
    return c.json({});
  });
  /** Waits a while for news, so that a reader sees everything as it happens. Without `since` it begins now. */
  app.get("/api/strap", async (c) => {
    const since = z.coerce.number().int().min(0).parse(c.req.query("since") ?? store.lastLine());
    let lines = store.lines(since);
    for (let tries = 0; !lines.length && tries < 50 && !c.req.raw.signal.aborted; tries++) {
      await Bun.sleep(options.patience ?? 500);
      lines = store.lines(since);
    }
    return c.json({ lines: lines.map(({ line }) => line), cursor: lines.at(-1)?.id ?? since });
  });
  app.get("/api/changes", (c) => {
    const cursor = z.coerce.number().int().min(0).parse(c.req.query("since") ?? 0);
    return c.json(store.changes(c.var.grant.id, cursor));
  });
  app.post("/api/connect-code", (c) => c.json(auth.connectCode()));
  app.post("/api/tokens", async (c) => {
    const { name } = z.object({ name: z.string().min(1).max(80) }).parse(await c.req.json());
    return c.json({ token: auth.createKey(name) });
  });
  app.get("/api/clients", (c) => c.json(auth.clients().map(({ id, name, created, used }) => ({ id, name, created, used: used ?? undefined }))));
  app.delete("/api/clients/:id", (c) => {
    const id = c.req.param("id");
    if (!auth.clients().some((client) => client.id === id)) throw new Refusal(400, "Diese Verbindung gibt es nicht mehr.");
    auth.revoke(id);
    return c.json({});
  });

  // --- OAuth 2.1 for MCP clients

  const open = cors({ origin: "*", allowHeaders: ["Authorization", "Content-Type", "Mcp-Protocol-Version", "Mcp-Session-Id"], exposeHeaders: ["WWW-Authenticate", "Mcp-Session-Id"] });
  for (const path of ["/.well-known/*", "/register", "/token", "/revoke", "/mcp"]) app.use(path, open);

  const resource = { resource: `${origin}/mcp`, authorization_servers: [origin], bearer_methods_supported: ["header"], scopes_supported: ["read"], resource_name: "VibeHealth" };
  app.get("/.well-known/oauth-protected-resource", (c) => c.json(resource));
  app.get("/.well-known/oauth-protected-resource/mcp", (c) => c.json(resource));
  const metadata = {
    issuer: origin,
    authorization_endpoint: `${origin}/authorize`,
    token_endpoint: `${origin}/token`,
    registration_endpoint: `${origin}/register`,
    revocation_endpoint: `${origin}/revoke`,
    response_types_supported: ["code"],
    grant_types_supported: ["authorization_code", "refresh_token"],
    token_endpoint_auth_methods_supported: ["none"],
    code_challenge_methods_supported: ["S256"],
    scopes_supported: ["read"],
    authorization_response_iss_parameter_supported: true,
  };
  app.get("/.well-known/oauth-authorization-server", (c) => c.json(metadata));
  app.get("/.well-known/oauth-authorization-server/mcp", (c) => c.json(metadata));

  app.post("/register", async (c) => {
    limit(c, registrations);
    const body = z.object({ client_name: z.string().max(200).optional(), redirect_uris: z.array(z.string().max(2000)).min(1).max(10) }).parse(await c.req.json());
    if (!body.redirect_uris.every(isRegistrable)) throw new Refusal(400, "This redirect_uri is not allowed.", "invalid_redirect_uri");
    const name = body.client_name?.trim().slice(0, 60) || "Unbekanntes Programm";
    return c.json({
      client_id: auth.register(name, body.redirect_uris), client_name: name, redirect_uris: body.redirect_uris,
      token_endpoint_auth_method: "none", grant_types: ["authorization_code", "refresh_token"], response_types: ["code"],
    }, 201);
  });

  /** Checks a request before anything is shown. A wrong address is never redirected to. */
  const readRequest = (fields: Record<string, string | undefined>) => {
    const client = fields.client_id && auth.client(fields.client_id);
    if (!client) return { problem: "Dieses Programm ist hier nicht angemeldet. Entferne die Verbindung dort und lege sie neu an." };
    const redirect = fields.redirect_uri ?? (client.redirects.length === 1 ? client.redirects[0]! : "");
    if (!isAllowedRedirect(client.redirects, redirect)) return { problem: "Die Rücksprungadresse passt nicht zu diesem Programm." };
    if (fields.response_type !== "code" || !fields.code_challenge || fields.code_challenge_method !== "S256") {
      return { problem: "Dieses Programm benutzt eine unsichere Anmeldung (PKCE mit S256 fehlt)." };
    }
    if (fields.resource && ![`${origin}/mcp`, origin, `${origin}/`].includes(fields.resource)) return { problem: "Die Anfrage gilt einem anderen Server." };
    return { client, redirect, challenge: fields.code_challenge, state: fields.state };
  };
  const target = (redirect: string) => {
    const url = new URL(redirect);
    return url.protocol === "https:" || url.protocol === "http:" ? url.host : url.protocol.replace(":", "");
  };
  const formSource = (redirect: string) => {
    const url = new URL(redirect);
    return url.protocol === "https:" || url.protocol === "http:" ? url.origin : url.protocol;
  };
  const names = ["client_id", "redirect_uri", "response_type", "code_challenge", "code_challenge_method", "state", "scope", "resource"];

  app.get("/authorize", (c) => {
    const query = c.req.query();
    const request = readRequest(query);
    if ("problem" in request) return html(c, problemPage(request.problem!), 400);
    const fields = Object.fromEntries(names.filter((name) => query[name] !== undefined).map((name) => [name, query[name]!]));
    return html(c, authorizePage(request.client.name, target(request.redirect), fields), 200, formSource(request.redirect));
  });

  app.post("/authorize", async (c) => {
    const form = z.record(z.string(), z.string()).parse(await c.req.parseBody());
    const request = readRequest(form);
    if ("problem" in request) return html(c, problemPage(request.problem!), 400);
    const fields = Object.fromEntries(names.filter((name) => form[name] !== undefined).map((name) => [name, form[name]!]));
    const again = (problem: string, status: 401 | 429) =>
      html(c, authorizePage(request.client.name, target(request.redirect), fields, problem), status, formSource(request.redirect));
    if (!attempts(address(c))) return again("Zu viele Versuche. Warte ein paar Minuten.", 429);
    const code = auth.approve(form.code ?? "", { client: request.client.id, name: request.client.name, redirect: request.redirect, challenge: request.challenge });
    if (!code) return again("Der Code stimmt nicht oder ist abgelaufen. Lass dir in der App einen neuen zeigen.", 401);
    const url = new URL(request.redirect);
    url.searchParams.set("code", code);
    if (request.state !== undefined) url.searchParams.set("state", request.state);
    url.searchParams.set("iss", origin);
    return c.redirect(url.toString(), 303);
  });

  app.post("/token", async (c) => {
    const form = z.record(z.string(), z.string()).parse(await c.req.parseBody());
    const reply = (tokens: { access: string; refresh: string; lifetime: number }) =>
      c.json({ access_token: tokens.access, refresh_token: tokens.refresh, token_type: "Bearer", expires_in: tokens.lifetime, scope: "read" });
    try {
      if (form.grant_type === "authorization_code") {
        return reply(auth.exchange(form.code ?? "", form.client_id ?? "", form.redirect_uri ?? "", form.code_verifier ?? ""));
      }
      if (form.grant_type === "refresh_token") return reply(auth.refresh(form.refresh_token ?? "", form.client_id ?? ""));
    } catch (error) {
      if (error instanceof Refusal) return c.json({ error: error.code, error_description: error.message }, error.status);
      throw error;
    }
    return c.json({ error: "unsupported_grant_type" }, 400);
  });

  app.post("/revoke", async (c) => {
    const form = z.record(z.string(), z.string()).parse(await c.req.parseBody());
    const grant = auth.find(`Bearer ${form.token ?? ""}`, ["oauth"]);
    if (grant) auth.revoke(grant.id);
    return c.body(null, 200);
  });

  // --- MCP

  app.all("/mcp", async (c) => {
    // The app's own token is accepted nowhere but in the app's interface.
    if (!auth.find(c.req.header("authorization"), ["oauth", "key"])) {
      c.header("WWW-Authenticate", `Bearer resource_metadata="${origin}/.well-known/oauth-protected-resource/mcp", scope="read"`);
      return c.json({ jsonrpc: "2.0", error: { code: -32001, message: "Sign in first." }, id: null }, 401);
    }
    if (c.req.method !== "POST") return c.json({ jsonrpc: "2.0", error: { code: -32000, message: "Method not allowed." }, id: null }, 405);
    return handleMcp(store, c.req.raw);
  });

  return app;
}
