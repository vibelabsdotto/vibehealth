import { afterAll, beforeAll, beforeEach, describe, expect, test } from "bun:test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import type { OAuthClientProvider } from "@modelcontextprotocol/sdk/client/auth.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { exportJWK, generateKeyPair, createLocalJWKSet, SignJWT } from "jose";
import { createApp } from "../src/app.ts";
import { digest, isAllowedRedirect, isRegistrable } from "../src/auth.ts";
import { openStore, type Store } from "../src/database.ts";

const setupCode = "test-setup-code-0123456789";
const audience = "to.vibelabs.vibehealth";
let store: Store, server: ReturnType<typeof Bun.serve>, base: string, sign: (sub: string, aud?: string) => Promise<string>;
let keys: ReturnType<typeof createLocalJWKSet>;

beforeAll(async () => {
  const pair = await generateKeyPair("RS256");
  keys = createLocalJWKSet({ keys: [{ ...(await exportJWK(pair.publicKey)), kid: "k", alg: "RS256" }] });
  sign = (sub, aud = audience) =>
    new SignJWT({}).setProtectedHeader({ alg: "RS256", kid: "k" }).setSubject(sub).setIssuer("https://appleid.apple.com").setAudience(aud).setIssuedAt().setExpirationTime("5m").sign(pair.privateKey);
});
beforeEach(() => {
  server?.stop(true);
  store = openStore(":memory:");
  server = Bun.serve({ port: 0, fetch: (request) => app.fetch(request) });
  base = `http://localhost:${server.port}`;
  const app = createApp(store, { publicUrl: base, setupCode, appleAudience: audience, appleKeys: keys, patience: 5 });
});
afterAll(() => server.stop(true));

const call = (method: string, path: string, token?: string, body?: unknown) =>
  fetch(base + path, { method, headers: { ...(token && { Authorization: `Bearer ${token}` }), "Content-Type": "application/json" }, body: body === undefined ? undefined : JSON.stringify(body) });
const signIn = async () => ((await (await call("POST", "/api/session/code", undefined, { code: setupCode, device: "Test" })).json()) as { token: string }).token;

const noon = Date.parse("2026-12-27T11:00:00Z") / 1000;
const day = (key: string, extra: object = {}) => ({
  key, origin: "strap", score: 71, hrv: 63.4, restingRate: 51.2, strain: 9.3, zones: [10, 5, 0, 0, 0], activities: [], factors: [{ kind: "hrv", value: 63.4, usual: [50, 60], effect: 0.6 }],
  baselineNights: 20, curve: { start: noon - 43_200, values: [50, 51, 0, 60] },
  night: { start: Date.parse(`${key}T00:00:00Z`) / 1000 - 5400, end: Date.parse(`${key}T06:00:00Z`) / 1000, hasStages: true, spans: [
    { stage: 2, start: Date.parse(`${key}T00:00:00Z`) / 1000 - 5400, end: Date.parse(`${key}T02:00:00Z`) / 1000 },
    { stage: 3, start: Date.parse(`${key}T02:00:00Z`) / 1000, end: Date.parse(`${key}T06:00:00Z`) / 1000 }] },
  ...extra,
});
const mood = (note: string, extra: object = {}) => ({ id: crypto.randomUUID(), date: noon, lightness: 0.8, tension: 0.2, note, deleted: false, updated: noon, ...extra });
const upload = (extra: object = {}) => ({ days: [], minutes: [], moods: [], moodEnabled: true, timeZone: "Europe/Berlin", ...extra });

const connect = async (token: string) => {
  const client = new Client({ name: "test", version: "1" });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${base}/mcp`), { requestInit: { headers: { Authorization: `Bearer ${token}` } } }));
  return client;
};
const result = async (client: Client, name: string, args: object = {}) => (await client.callTool({ name, arguments: args as Record<string, unknown> })) as { structuredContent: any; isError?: boolean };

describe("Nobody gets in without signing in", () => {
  test.each([
    ["GET", "/api/changes"], ["POST", "/api/sync"], ["POST", "/api/connect-code"], ["POST", "/api/tokens"], ["GET", "/api/clients"], ["DELETE", "/api/clients/x"],
    ["DELETE", "/api/account"], ["DELETE", "/api/session"], ["GET", "/api/anything"], ["POST", "/mcp"], ["GET", "/mcp"], ["DELETE", "/mcp"], ["GET", "/api/strap"], ["POST", "/api/strap"],
  ])("%s %s", async (method, path) => {
    for (const token of [undefined, "wrong", "vh_wrong"]) expect((await call(method, path, token, method === "POST" ? {} : undefined)).status).toBe(401);
  });

  test("wrong setup codes are refused and limited", async () => {
    const answers = [];
    for (let attempt = 0; attempt < 22; attempt++) answers.push((await call("POST", "/api/session/code", undefined, { code: `wrong ${attempt}` })).status);
    expect(answers.slice(0, 20).every((status) => status === 401)).toBe(true);
    expect(answers.at(-1)).toBe(429);
  });

  test("without a setup code nobody can sign in with one", async () => {
    const app = createApp(openStore(":memory:"), { publicUrl: base, appleAudience: audience, appleKeys: keys });
    for (const code of ["", "undefined"]) {
      expect((await app.request("/api/session/code", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ code }) })).status).toBe(401);
    }
  });

  test("tokens only open their own door", async () => {
    const device = await signIn();
    const { token: key } = (await (await call("POST", "/api/tokens", device, { name: "Skript" })).json()) as { token: string };
    expect((await call("POST", "/mcp", device, {})).status).toBe(401);
    expect((await call("GET", "/api/changes", key)).status).toBe(401);
    expect((await call("DELETE", "/api/account", key)).status).toBe(401);
  });
});

test("the first Apple account owns the server", async () => {
  const enter = async (token: string) => (await call("POST", "/api/session/apple", undefined, { identityToken: token })).status;
  expect(await enter("nonsense")).toBe(401);
  expect(await enter(await sign("owner", "com.other.app"))).toBe(401);
  expect(await enter(await sign("owner"))).toBe(200);
  expect(await enter(await sign("somebody else"))).toBe(403);
  expect(await enter(await sign("owner"))).toBe(200);
});

test("data reaches other devices and comes back complete", async () => {
  const first = await signIn(), second = await signIn();
  const minutes = Array.from({ length: 5000 }, (_, index) => [noon + index * 60, 612, 58, 66]);
  expect((await call("POST", "/api/sync", first, upload({ days: [day("2026-12-26"), day("2026-12-27")], minutes, moods: [mood("Gut")] }))).status).toBe(200);
  await call("POST", "/api/sync", first, upload({ minutes: minutes.map(([time, ...rest]) => [time! + 5000 * 60, ...rest]) }));
  let cursor = 0, received = { days: 0, minutes: 0, moods: 0 }, isComplete = false, rounds = 0;
  while (!isComplete && rounds++ < 10) {
    const page = (await (await call("GET", `/api/changes?since=${cursor}`, second)).json()) as any;
    received.days += page.days.length; received.minutes += page.minutes.length; received.moods += page.moods.length;
    cursor = page.cursor; isComplete = page.isComplete;
  }
  expect(received).toEqual({ days: 2, minutes: 10_000, moods: 1 });
  expect(((await (await call("GET", "/api/changes?since=0", first)).json()) as any).days).toEqual([]);
});

test("WHOOP account values never replace strap data", async () => {
  const token = await signIn();
  await call("POST", "/api/sync", token, upload({ days: [day("2026-12-26", { origin: "whoop", score: 10 })] }));
  await call("POST", "/api/sync", token, upload({ days: [day("2026-12-26", { score: 80 })] }));
  await call("POST", "/api/sync", token, upload({ days: [day("2026-12-26", { origin: "whoop", score: 10 })] }));
  expect(store.days("2026-12-26", "2026-12-26")[0]!.score).toBe(80);
});

test("a piece of a strap day never replaces a full day from the WHOOP account", async () => {
  const token = await signIn();
  const stored = () => store.days("2026-01-29", "2026-01-29")[0]!;
  const full = day("2026-01-29", { origin: "whoop", score: 64 });
  await call("POST", "/api/sync", token, upload({ days: [day("2026-01-29", { score: undefined, night: undefined })] }));
  await call("POST", "/api/sync", token, upload({ days: [full] }));
  expect(stored()).toMatchObject({ origin: "whoop", score: 64 });
  const short = { ...full.night, end: full.night.start + 7200, spans: [{ stage: 2, start: full.night.start, end: full.night.start + 7200 }] };
  for (const night of [undefined, short]) await call("POST", "/api/sync", token, upload({ days: [day("2026-01-29", { score: 12, night })] }));
  expect(stored()).toMatchObject({ origin: "whoop", score: 64 });
  await call("POST", "/api/sync", token, upload({ days: [day("2026-01-29", { score: 70 })] }));
  expect(stored()).toMatchObject({ origin: "strap", score: 70 });
});

test("a night set by hand stays, however short it is", async () => {
  const token = await signIn();
  const full = day("2026-01-29", { origin: "whoop", score: 64 }), end = full.night.start + 7200;
  const night = { ...full.night, end, spans: [{ stage: 2, start: full.night.start, end }] };
  const edited = { score: 12, night, sleepEdit: { start: night.start, end, before: full.night }, naps: [{ start: end + 36_000, end: end + 38_400 }] };
  await call("POST", "/api/sync", token, upload({ days: [full] }));
  await call("POST", "/api/sync", token, upload({ days: [day("2026-01-29", edited)] }));
  await call("POST", "/api/sync", token, upload({ days: [full] }));
  expect(store.days("2026-01-29", "2026-01-29")[0]).toMatchObject({ origin: "strap", ...edited });
  const client = await connect(((await (await call("POST", "/api/tokens", token, { name: "Test" })).json()) as { token: string }).token);
  expect((await result(client, "get_day", { date: "2026-01-29" })).structuredContent.sleep).toMatchObject({ times_set_by_hand: true, hours_asleep: 2, naps: [{ minutes: 40 }] });
});

test("the newest version of a mood wins and a deleted note is gone", async () => {
  const token = await signIn(), entry = mood("Alt");
  await call("POST", "/api/sync", token, upload({ moods: [{ ...entry, note: "Neu", gratitude: ["Insgeheim"], updated: noon + 10 }] }));
  await call("POST", "/api/sync", token, upload({ moods: [entry] }));
  expect(store.moods(0, noon + 1)[0]!.note).toBe("Neu");
  expect(store.moods(0, noon + 1)[0]!.gratitude).toEqual(["Insgeheim"]);
  await call("POST", "/api/sync", token, upload({ moods: [{ ...entry, note: "Geheim", deleted: true, updated: noon + 20 }] }));
  expect(store.moods(0, noon + 1)).toEqual([]);
  expect(JSON.stringify(store.db.query("SELECT * FROM mood").all())).not.toMatch(/geheim/i);
});

test("broken uploads are refused as a whole", async () => {
  const token = await signIn();
  for (const body of [{}, upload({ days: [{ key: "heute" }] }), upload({ minutes: [[noon, 600]] }), upload({ moods: [mood("x", { lightness: 7 })] })]) {
    expect((await call("POST", "/api/sync", token, body)).status).toBe(400);
  }
  expect(store.span().count).toBe(0);
});

describe("MCP", () => {
  test("answers questions about days, sleep, heart rate and mood", async () => {
    const device = await signIn();
    const minutes = Array.from({ length: 60 }, (_, index) => [noon + index * 60, 700 + index, 60, 90]);
    await call("POST", "/api/sync", device, upload({ days: [day("2026-12-26", { score: 40 }), day("2026-12-27")], minutes, moods: [mood("Langer Spaziergang", { gratitude: ["Sonne", "Kaffee"] })] }));
    const { token } = (await (await call("POST", "/api/tokens", device, { name: "Skript" })).json()) as { token: string };
    const client = await connect(token);
    expect((await client.listTools()).tools.map((tool) => tool.name).sort()).toEqual(["get_day", "get_days", "get_heart_rate", "get_moods", "get_sleep"]);
    const latest = (await result(client, "get_day")).structuredContent;
    expect(latest).toMatchObject({ date: "2026-12-27", recovery_percent: 71, recovery_color: "green", hrv_ms: 63, mood: [{ at: "2026-12-27T12:00", note: "Langer Spaziergang", grateful_for: ["Sonne", "Kaffee"] }], sleep: { fell_asleep: "2026-12-26T23:30", hours_asleep: 7.5 } });
    expect((await result(client, "get_days", { from: "2026-12-01", to: "2026-12-27" })).structuredContent.statistics.recovery_percent).toEqual({ average: 55.5, lowest: 40, highest: 71, days: 2 });
    expect((await result(client, "get_sleep", { date: "2026-12-27" })).structuredContent.phases).toHaveLength(2);
    const rate = (await result(client, "get_heart_rate", { date: "2026-12-27", from: "12:00", to: "13:00", minutes: 30 })).structuredContent.heart_rate;
    expect(rate).toEqual([{ at: "12:00", average: 71, lowest: 60, highest: 90 }, { at: "12:30", average: 74, lowest: 60, highest: 90 }]);
    expect((await result(client, "get_moods", { from: "2026-12-01", to: "2026-12-31", contains: "spazier" })).structuredContent.entries[0]).toMatchObject({ recovery_percent_that_day: 71 });
    expect((await result(client, "get_day", { date: "2020-01-01" })).isError).toBe(true);
    await client.close();
  });

  test("mood disappears completely when it is switched off", async () => {
    const device = await signIn();
    await call("POST", "/api/sync", device, upload({ days: [day("2026-12-27")], moods: [mood("Privat")], moodEnabled: false }));
    const { token } = (await (await call("POST", "/api/tokens", device, { name: "Skript" })).json()) as { token: string };
    const client = await connect(token);
    const { tools } = await client.listTools();
    expect(JSON.stringify(tools).toLowerCase()).not.toContain("mood");
    expect((client.getInstructions() ?? "").toLowerCase()).not.toContain("mood");
    expect(JSON.stringify(await result(client, "get_day"))).not.toMatch(/Privat|mood/);
    await client.close();
  });

  test("a real client signs in through OAuth, refreshes and can be removed", async () => {
    const device = await signIn();
    await call("POST", "/api/sync", device, upload({ days: [day("2026-12-27")] }));
    let page = "", information: any, tokens: any, verifier = "";
    const provider: OAuthClientProvider = {
      redirectUrl: "http://localhost:9999/callback",
      clientMetadata: { client_name: "Claude <b>", redirect_uris: ["http://localhost:9999/callback"], token_endpoint_auth_method: "none" },
      clientInformation: () => information, saveClientInformation: (value) => { information = value; },
      tokens: () => tokens, saveTokens: (value) => { tokens = value; },
      redirectToAuthorization: (url) => { page = url.toString(); },
      saveCodeVerifier: (value) => { verifier = value; }, codeVerifier: () => verifier,
    };
    const transport = new StreamableHTTPClientTransport(new URL(`${base}/mcp`), { authProvider: provider });
    await expect(new Client({ name: "test", version: "1" }).connect(transport)).rejects.toThrow();
    expect(page).toStartWith(`${base}/authorize?`);

    const shown = await (await fetch(page)).text();
    expect(shown).toContain("Claude &#60;b&#62;");
    const submit = (code: string) => fetch(`${base}/authorize`, { method: "POST", redirect: "manual", body: new URLSearchParams([...new URL(page).searchParams, ["code", code]]) });
    expect((await submit("AAAA-AAAA")).status).toBe(401);
    const { code } = (await (await call("POST", "/api/connect-code", device, {})).json()) as { code: string };
    const answer = await submit(code.toLowerCase());
    expect(answer.status).toBe(303);
    expect((await submit(code)).status).toBe(401);

    const authorization = new URL(answer.headers.get("location")!).searchParams.get("code")!;
    await transport.finishAuth(authorization);
    const again = await fetch(`${base}/token`, { method: "POST", body: new URLSearchParams({ grant_type: "authorization_code", code: authorization, client_id: information.client_id, redirect_uri: "http://localhost:9999/callback", code_verifier: verifier }) });
    expect(again.status).toBe(400);

    const client = new Client({ name: "test", version: "1" });
    await client.connect(new StreamableHTTPClientTransport(new URL(`${base}/mcp`), { authProvider: provider }));
    expect((await result(client, "get_day")).structuredContent.recovery_percent).toBe(71);

    const old = tokens.refresh_token;
    const refresh = (token: string) => fetch(`${base}/token`, { method: "POST", body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: token, client_id: information.client_id }) });
    const renewed = (await (await refresh(old)).json()) as any;
    expect((await refresh(old)).status).toBe(400);
    expect((await call("POST", "/mcp", renewed.refresh_token, {})).status).toBe(401);

    const [entry] = (await (await call("GET", "/api/clients", device)).json()) as any[];
    expect(entry.name).toBe("Claude <b>");
    expect((await call("DELETE", `/api/clients/${entry.id}`, device)).status).toBe(200);
    expect((await call("POST", "/mcp", renewed.access_token, {})).status).toBe(401);
    expect((await refresh(renewed.refresh_token)).status).toBe(400);
  });

  test("a stolen code is worthless without its verifier", async () => {
    const device = await signIn();
    const { client_id } = (await (await call("POST", "/register", undefined, { client_name: "X", redirect_uris: ["https://example.com/cb"] })).json()) as { client_id: string };
    const ask = (extra: object) => new URLSearchParams({ client_id, redirect_uri: "https://example.com/cb", response_type: "code", code_challenge: digest("v".repeat(43)), code_challenge_method: "S256", ...extra } as Record<string, string>);
    for (const bad of [{ redirect_uri: "https://evil.example/cb" }, { code_challenge_method: "plain" }, { client_id: "unknown" }, { resource: "https://other.example/mcp" }]) {
      const answer = await fetch(`${base}/authorize?${ask(bad)}`, { redirect: "manual" });
      expect(answer.status).toBe(400);
      expect(answer.headers.get("location")).toBeNull();
    }
    const { code } = (await (await call("POST", "/api/connect-code", device, {})).json()) as { code: string };
    const answer = await fetch(`${base}/authorize`, { method: "POST", redirect: "manual", body: ask({ code }) });
    const stolen = new URL(answer.headers.get("location")!).searchParams.get("code")!;
    expect((await fetch(`${base}/token`, { method: "POST", body: new URLSearchParams({ grant_type: "authorization_code", code: stolen, client_id, redirect_uri: "https://example.com/cb", code_verifier: "wrong" }) })).status).toBe(400);
  });
});

test("redirect addresses", () => {
  expect(["https://claude.ai/api/mcp/auth_callback", "http://localhost:1234/cb", "http://127.0.0.1/cb", "cursor://anysphere.cursor/cb"].every(isRegistrable)).toBe(true);
  expect(["http://example.com/cb", "javascript:alert(1)", "data:text/html,x", "https://a.b/#x", "https://user@a.b/", "file:///etc/passwd", "nonsense"].some(isRegistrable)).toBe(false);
  expect(isAllowedRedirect(["http://localhost:1/cb"], "http://localhost:2/cb")).toBe(true);
  expect(isAllowedRedirect(["http://localhost:1/cb"], "http://localhost:2/other")).toBe(false);
  expect(isAllowedRedirect(["https://a.b/cb"], "https://a.b/cb2")).toBe(false);
});

test("what passes between app and strap can be read along as it happens", async () => {
  const token = await signIn();
  const read = async (path: string) => (await call("GET", path, token)).json() as Promise<{ lines: string[]; cursor: number }>;
  await call("POST", "/api/strap", token, { lines: ["1 < aa", "2 > bb"] });
  const { cursor } = await read("/api/strap?since=0");
  const waiting = read("/api/strap");
  await call("POST", "/api/strap", token, { lines: ["3 # Verbunden"] });
  expect((await waiting).lines).toEqual(["3 # Verbunden"]);
  expect((await read(`/api/strap?since=${cursor}`)).lines).toEqual(["3 # Verbunden"]);
  expect((await read("/api/strap")).lines).toEqual([]);
});

test("deleting the account removes everything including every access", async () => {
  const token = await signIn();
  await call("POST", "/api/sync", token, upload({ days: [day("2026-12-27")], minutes: [[noon, 600, 55, 65]], moods: [mood("Weg")] }));
  await call("POST", "/api/strap", token, { lines: ["1 < aa"] });
  expect((await call("DELETE", "/api/account", token)).status).toBe(200);
  expect((await call("GET", "/api/changes", token)).status).toBe(401);
  for (const table of ["strap_line", "day", "minute", "mood", "token", "grant_", "code", "client", "setting"]) expect(store.db.query(`SELECT * FROM ${table}`).all()).toEqual([]);
});
