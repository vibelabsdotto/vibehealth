/**
 * Checks a running server from the outside, the way the app and an AI client use it:
 * nothing opens without signing in, then OAuth with a one-time code, then every MCP tool.
 * Writes one mood entry with a note, reads it through MCP and removes it again. Prints no health values.
 *
 *   SETUP_CODE=… bun scripts/check-live.ts https://health.example.com
 */
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import type { OAuthClientProvider } from "@modelcontextprotocol/sdk/client/auth.js";
import { UnauthorizedError } from "@modelcontextprotocol/sdk/client/auth.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import type { OAuthClientInformationMixed, OAuthTokens } from "@modelcontextprotocol/sdk/shared/auth.js";

const server = process.argv[2];
const setupCode = process.env.SETUP_CODE;
if (!server || !setupCode) throw new Error("Usage: SETUP_CODE=… bun scripts/check-live.ts <server>");

let failures = 0;
const check = (name: string, isFine: boolean, detail: unknown = "") => {
  if (!isFine) failures++;
  console.log(`${isFine ? "ok  " : "FAIL"} ${name}${detail === "" ? "" : ` (${detail})`}`);
};
const call = (method: string, path: string, body?: unknown, token?: string) =>
  fetch(new URL(path, server), {
    method, redirect: "manual", body: body === undefined ? undefined : JSON.stringify(body),
    headers: { "Content-Type": "application/json", ...(token && { Authorization: `Bearer ${token}` }) },
  });

// Without signing in
const closed: [string, string, unknown?][] = [["GET", "/api/changes"], ["POST", "/api/sync", { days: [], minutes: [], moods: [] }], ["POST", "/api/connect-code", {}],
  ["POST", "/api/tokens", { name: "x" }], ["GET", "/api/clients"], ["GET", "/api/strap"], ["POST", "/api/strap", { lines: [] }], ["DELETE", "/api/session"], ["DELETE", "/api/account"], ["GET", "/mcp"],
  ["POST", "/mcp", { jsonrpc: "2.0", id: 1, method: "tools/list" }]];
for (const [method, path, body] of closed) {
  const bare = await call(method, path, body), wrong = await call(method, path, body, "wrong");
  check(`${method} ${path} stays closed`, bare.status === 401 && wrong.status === 401, `${bare.status}, ${wrong.status}`);
}

// As the app
const session = await call("POST", "/api/session/code", { code: setupCode, device: "Live check" });
check("App signs in with the setup code", session.ok, session.status);
const { token } = (await session.json()) as { token: string };
check("The app's token does not open MCP", (await call("POST", "/mcp", { jsonrpc: "2.0", id: 1, method: "tools/list" }, token)).status === 401);
const note = `Live check ${crypto.randomUUID()}`;
const mood = { id: crypto.randomUUID().toUpperCase(), date: Date.now() / 1000, updated: Date.now() / 1000, lightness: 0.8, tension: 0.2, note, deleted: false };
check("App sends a mood with a note", (await call("POST", "/api/sync", { days: [], minutes: [], moods: [mood] }, token)).ok);

try {
  // As an AI client: register, open the sign-in page, type the code from the app, come back
  let verifier = "", page: URL | undefined, information: OAuthClientInformationMixed | undefined, tokens: OAuthTokens | undefined;
  const provider: OAuthClientProvider = {
    redirectUrl: "http://localhost:33418/callback",
    clientMetadata: { client_name: "Live check", redirect_uris: ["http://localhost:33418/callback"], grant_types: ["authorization_code", "refresh_token"], response_types: ["code"], token_endpoint_auth_method: "none" },
    clientInformation: () => information, saveClientInformation: (value) => void (information = value),
    tokens: () => tokens, saveTokens: (value) => void (tokens = value),
    redirectToAuthorization: (url) => void (page = url),
    saveCodeVerifier: (value) => void (verifier = value), codeVerifier: () => verifier,
  };
  const url = new URL("/mcp", server);
  const first = new StreamableHTTPClientTransport(url, { authProvider: provider });
  const refused = await new Client({ name: "live-check", version: "1.0.0" }).connect(first).then(() => false, (error) => error instanceof UnauthorizedError);
  check("MCP client is sent to the sign-in page", refused && page?.pathname === "/authorize");

  const form = new URLSearchParams(page!.searchParams);
  form.set("code", "AAAA-AAAA");
  check("A wrong code is refused", (await fetch(page!, { method: "POST", body: form, redirect: "manual" })).status === 401);
  const connect = (await (await call("POST", "/api/connect-code", {}, token)).json()) as { code: string };
  form.set("code", connect.code);
  const answer = await fetch(page!, { method: "POST", body: form, redirect: "manual" });
  const back = new URL(answer.headers.get("location") ?? "http://missing");
  check("The code from the app grants access", answer.status === 303 && back.searchParams.has("code"), answer.status);
  await first.finishAuth(back.searchParams.get("code")!);
  check("The AI client's token does not open the app's interface", (await call("GET", "/api/changes", undefined, tokens!.access_token)).status === 401);

  const client = new Client({ name: "live-check", version: "1.0.0" });
  await client.connect(new StreamableHTTPClientTransport(url, { authProvider: provider }));
  const { tools } = await client.listTools();
  check("MCP lists its tools", tools.length >= 5, tools.map((tool) => tool.name).join(", "));
  check("Every tool is read-only", tools.every((tool) => tool.annotations?.readOnlyHint));
  const ask = async (name: string, values: Record<string, unknown>) => {
    const result = await client.callTool({ name, arguments: values });
    return JSON.stringify(result.structuredContent ?? result.content);
  };
  const day = (offset: number) => new Date(Date.now() - offset * 86_400_000).toISOString().slice(0, 10);
  const days = await ask("get_days", { from: day(60), to: day(0) });
  check("get_days answers", days.includes("recovery_percent"), `${days.match(/recovery_percent/g)?.length ?? 0} days with recovery, ${days.match(/blood_oxygen_percent/g)?.length ?? 0} with blood oxygen`);
  for (const [name, values] of [["get_day", { date: day(1) }], ["get_sleep", { date: day(1) }], ["get_heart_rate", { date: day(1), from: "08:00", to: "12:00" }]] as const) {
    const text = await ask(name, values).catch((error) => `error ${error}`);
    check(`${name} answers`, !/^error|invalid/i.test(text), text.includes("There is no") ? "nothing recorded for that time" : `${text.length} characters`);
  }
  const found = await ask("get_moods", { from: day(1), to: day(-1) });
  check("get_moods returns the entry with its note", found.includes(note));
  await client.close();
} finally {
  await call("POST", "/api/sync", { days: [], minutes: [], moods: [{ ...mood, note: "", deleted: true, updated: Date.now() / 1000 + 1 }] }, token);
  const clients = (await (await call("GET", "/api/clients", undefined, token)).json()) as { id: string; name: string }[];
  for (const client of clients.filter((client) => client.name === "Live check")) await call("DELETE", `/api/clients/${client.id}`, undefined, token);
  check("Test entry and test connection are gone", (await call("DELETE", "/api/session", undefined, token)).ok && (await call("GET", "/api/changes", undefined, token)).status === 401);
}
console.log(failures ? `${failures} failed` : "Everything fine");
process.exit(failures ? 1 : 0);
