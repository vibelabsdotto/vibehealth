import { createHash, randomBytes, randomInt, timingSafeEqual } from "node:crypto";
import { createRemoteJWKSet, jwtVerify } from "jose";
import type { Store } from "./database.ts";

const DAY = 86_400;
const now = () => Date.now() / 1000;
export const digest = (text: string) => createHash("sha256").update(text).digest("base64url");
const secret = (prefix: string) => `${prefix}_${randomBytes(32).toString("base64url")}`;

export class Refusal extends Error {
  constructor(public status: 400 | 401 | 403 | 429, message: string, public code = "invalid_request") {
    super(message);
  }
}

export type Grant = { id: string; kind: "device" | "key" | "oauth"; name: string; client: string | null; created: number; used: number | null };

/** Tokens and codes are only ever stored as hashes. */
export function createAuth(store: Store, options: { setupCode?: string; appleAudience: string; appleKeys?: Parameters<typeof jwtVerify>[1] }) {
  const { db } = store;
  const appleKeys = options.appleKeys ?? createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys"));

  const newGrant = (kind: Grant["kind"], name: string, client: string | null = null) => {
    const id = crypto.randomUUID();
    db.query("INSERT INTO grant_ VALUES (?, ?, ?, ?, ?, NULL)").run(id, kind, name.slice(0, 80) || "Unbenannt", client, now());
    return id;
  };

  const issue = (grant: string, kind: "access" | "refresh", lifetime: number | null) => {
    const token = secret(kind === "access" ? "vh" : "vhr");
    db.query("INSERT INTO token VALUES (?, ?, ?, ?)").run(digest(token), grant, kind, lifetime === null ? null : now() + lifetime);
    return token;
  };

  const revoke = db.transaction((grant: string) => {
    db.query("DELETE FROM token WHERE grant_id = ?").run(grant);
    db.query("DELETE FROM grant_ WHERE id = ?").run(grant);
  });

  /** One-time use: reading a code removes it. */
  const takeCode = (kind: string, code: string) => {
    db.query("DELETE FROM code WHERE expires < ?").run(now());
    return db.query<{ body: string }, [string, string]>("DELETE FROM code WHERE hash = ? AND kind = ? RETURNING body").get(digest(code), kind)?.body;
  };
  const putCode = (kind: string, code: string, body: unknown, lifetime: number) => {
    const expires = now() + lifetime;
    db.query("INSERT INTO code VALUES (?, ?, ?, ?)").run(digest(code), kind, JSON.stringify(body), expires);
    return expires;
  };

  return {
    revoke,

    find(header: string | undefined, kinds: Grant["kind"][]): Grant | undefined {
      const token = header?.match(/^Bearer\s+(\S+)$/i)?.[1];
      if (!token) return;
      const grant = db.query<Grant, [string, number]>(
        "SELECT g.* FROM token t JOIN grant_ g ON g.id = t.grant_id WHERE t.hash = ? AND t.kind = 'access' AND (t.expires IS NULL OR t.expires > ?)",
      ).get(digest(token), now());
      if (!grant || !kinds.includes(grant.kind)) return;
      if ((grant.used ?? 0) < now() - 60) db.query("UPDATE grant_ SET used = ? WHERE id = ?").run(now(), grant.id);
      return grant;
    },

    clients: () => db.query<Grant, []>("SELECT * FROM grant_ WHERE kind <> 'device' ORDER BY created DESC").all(),

    // Signing in from the app

    async signInWithApple(identityToken: string, device: string) {
      const { payload } = await jwtVerify(identityToken, appleKeys, { issuer: "https://appleid.apple.com", audience: options.appleAudience })
        .catch(() => { throw new Refusal(401, "Apple konnte die Anmeldung nicht bestätigen."); });
      if (!payload.sub) throw new Refusal(401, "Apple konnte die Anmeldung nicht bestätigen.");
      const subject = digest(payload.sub);
      const owner = store.get("owner");
      if (owner && owner !== subject) throw new Refusal(403, "Dieser Server gehört schon jemand anderem.");
      // The first person to sign in with this app owns the server.
      if (!owner) store.set("owner", subject);
      return issue(newGrant("device", device), "access", null);
    },

    signInWithCode(code: string, device: string) {
      const expected = options.setupCode;
      if (!expected || !timingSafeEqual(Buffer.from(digest(code)), Buffer.from(digest(expected)))) throw new Refusal(401, "Dieser Code stimmt nicht.");
      return issue(newGrant("device", device), "access", null);
    },

    createKey: (name: string) => issue(newGrant("key", name), "access", null),

    // Connecting an AI

    /** Eight characters without lookalikes, valid for ten minutes and one use. */
    connectCode() {
      const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
      const code = Array.from({ length: 8 }, () => alphabet[randomInt(alphabet.length)]).join("");
      db.query("DELETE FROM code WHERE kind = 'connect'").run();
      const expires = putCode("connect", code, {}, 600);
      return { code: `${code.slice(0, 4)}-${code.slice(4)}`, expires };
    },

    register(name: string, redirects: string[]) {
      // Registration is open by design of the MCP specification. Unused entries do not pile up.
      db.query("DELETE FROM client WHERE created < ? AND id NOT IN (SELECT client FROM grant_ WHERE client IS NOT NULL)").run(now() - DAY);
      const id = crypto.randomUUID();
      db.query("INSERT INTO client VALUES (?, ?, ?, ?)").run(id, name, JSON.stringify(redirects), now());
      return id;
    },

    client(id: string) {
      const row = db.query<{ id: string; name: string; redirects: string }, [string]>("SELECT * FROM client WHERE id = ?").get(id);
      return row && { id: row.id, name: row.name, redirects: JSON.parse(row.redirects) as string[] };
    },

    approve(connectCode: string, request: { client: string; name: string; redirect: string; challenge: string }) {
      const typed = connectCode.toUpperCase().replace(/[^A-Z0-9]/g, "");
      if (takeCode("connect", typed) === undefined) return;
      const code = secret("vhc");
      putCode("authorization", code, request, 60);
      return code;
    },

    exchange: db.transaction((code: string, client: string, redirect: string, verifier: string) => {
      const body = takeCode("authorization", code);
      if (!body) throw new Refusal(400, "The code is invalid or expired.", "invalid_grant");
      const request = JSON.parse(body) as { client: string; name: string; redirect: string; challenge: string };
      if (request.client !== client || request.redirect !== redirect || digest(verifier) !== request.challenge) {
        throw new Refusal(400, "The code does not belong to this request.", "invalid_grant");
      }
      const grant = newGrant("oauth", request.name, client);
      return { access: issue(grant, "access", DAY), refresh: issue(grant, "refresh", 180 * DAY), lifetime: DAY };
    }),

    refresh: db.transaction((token: string, client: string) => {
      const row = db.query<{ grant_id: string }, [string, number, string]>(
        "SELECT t.grant_id FROM token t JOIN grant_ g ON g.id = t.grant_id WHERE t.hash = ? AND t.kind = 'refresh' AND t.expires > ? AND g.client = ?",
      ).get(digest(token), now(), client);
      if (!row) throw new Refusal(400, "The refresh token is invalid or expired.", "invalid_grant");
      db.query("DELETE FROM token WHERE grant_id = ? AND (hash = ? OR expires < ?)").run(row.grant_id, digest(token), now());
      return { access: issue(row.grant_id, "access", DAY), refresh: issue(row.grant_id, "refresh", 180 * DAY), lifetime: DAY };
    }),
  };
}

/** Exact match, except that programs on the user's own computer may pick any port. */
export function isAllowedRedirect(registered: string[], wanted: string) {
  if (registered.includes(wanted)) return true;
  if (!URL.canParse(wanted)) return false;
  const target = new URL(wanted);
  if (!isLoopback(target)) return false;
  return registered.some((entry) => {
    const known = new URL(entry);
    return isLoopback(known) && known.hostname === target.hostname && known.pathname === target.pathname && known.search === target.search;
  });
}

const isLoopback = (url: URL) => url.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);

export function isRegistrable(redirect: string) {
  if (!URL.canParse(redirect)) return false;
  const url = new URL(redirect);
  if (url.hash || url.username) return false;
  if (url.protocol === "https:" || isLoopback(url)) return true;
  // Private schemes of desktop apps, for example cursor://
  return /^[a-z][a-z0-9+.-]+:$/.test(url.protocol) && !["http:", "javascript:", "data:", "file:", "blob:", "vbscript:", "about:"].includes(url.protocol);
}

/** At most `limit` attempts per address and window. */
export function createLimiter(limit: number, windowSeconds: number) {
  const seen = new Map<string, { count: number; until: number }>();
  return (address: string) => {
    if (seen.size > 10_000) for (const [key, entry] of seen) if (entry.until < now()) seen.delete(key);
    const entry = seen.get(address);
    if (!entry || entry.until < now()) {
      seen.set(address, { count: 1, until: now() + windowSeconds });
      return true;
    }
    entry.count += 1;
    return entry.count <= limit;
  };
}
