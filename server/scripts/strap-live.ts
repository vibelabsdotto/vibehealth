/**
 * Shows in the terminal what passes between the app and the strap, as it happens.
 * Turn on "Live-Einblick" in the app first. These are real measurements, so mind where the output goes.
 *
 *   SETUP_CODE=… bun scripts/strap-live.ts https://health.example.com [--since <number>] [--raw]
 */
const [server, ...flags] = process.argv.slice(2);
const code = process.env.SETUP_CODE;
if (!server || !code) throw new Error("Usage: SETUP_CODE=… bun scripts/strap-live.ts <server> [--since <number>] [--raw]");
const isRaw = flags.includes("--raw");
let cursor = flags.includes("--since") ? flags[flags.indexOf("--since") + 1] : undefined;

const call = async (method: string, path: string, token?: string, body?: unknown) => {
  const answer = await fetch(new URL(path, server), {
    method, body: body === undefined ? undefined : JSON.stringify(body),
    headers: { "Content-Type": "application/json", ...(token && { Authorization: `Bearer ${token}` }) },
  });
  if (!answer.ok) throw new Error(`${method} ${path}: ${answer.status}`);
  return answer.json() as Promise<any>;
};

const types: Record<number, string> = { 35: "command", 36: "response", 40: "realtime", 43: "raw", 47: "history", 48: "event", 49: "marker", 50: "console", 51: "motion" };
const commands: Record<number, string> = { 7: "versionInfo", 10: "setClock", 11: "getClock", 20: "abortHistory", 22: "sendHistory", 23: "historyResult", 26: "battery", 34: "dataRange", 35: "hello", 63: "rawRealtime", 68: "runAlarm", 79: "haptics" };
const clock = (seconds: number) => new Date(seconds * 1000).toLocaleTimeString("de-DE");

/** Offsets count from the first byte of the frame. */
function explain(hex: string) {
  const frame = Buffer.from(hex, "hex"), type = frame[4]!, code = frame[6]!;
  const name = types[type] ?? `type ${type}`;
  if (type === 47 && frame[5] === 24 && frame.length >= 100) {
    const [slot2, slot3] = [frame[81]! & 15, frame[83]! & 15];
    return `${name} ${clock(frame.readUInt32LE(11))} pulse ${frame[21]} rr ${frame[22]} steps ${frame.readUInt32LE(92)} skin ${frame.readUInt16LE(76) / 10} state ${(frame[84]! >> 4) & 3}`
      + ` light ${slot2}/${slot3} oxygen ${frame[86]} motion ${frame[89]} gravity ${[40, 44, 48].map((at) => frame.readFloatLE(at).toFixed(2)).join(" ")}`;
  }
  if (type === 35 || type === 36) return `${name} ${commands[code] ?? code} ${hex.slice(14, -8)}`;
  if (type === 50) return `${name} ${frame.subarray(7, -4).toString("latin1").replace(/[^ -~]+/g, " ")}`;
  if (type === 49) return `${name} ${["", "start", "end", "complete"][code] ?? code}`;
  return `${name} ${type === 47 ? `layout ${frame[5]}` : code} ${hex.slice(14, -8)}`;
}

const { token } = await call("POST", "/api/session/code", undefined, { code, device: "Live-Einblick" });
const leave = async () => { await call("DELETE", "/api/session", token).catch(() => {}); process.exit(); };
process.on("SIGINT", leave);
process.on("SIGTERM", leave);
for (;;) {
  try {
    const news = await call("GET", `/api/strap${cursor === undefined ? "" : `?since=${cursor}`}`, token);
    cursor = String(news.cursor);
    for (const line of news.lines as string[]) {
      const [time, direction, ...rest] = line.split(" ");
      const text = rest.join(" ");
      if (direction === "=" && !isRaw) { console.log(clock(Number(time)), "= stored minute,", text.split(";").length, "seconds"); continue; }
      console.log(clock(Number(time)), direction, direction === "<" || direction === ">" ? explain(text) + (isRaw ? `\n  ${text}` : "") : text);
    }
  } catch (error) {
    console.error(String(error));
    await Bun.sleep(3000);
  }
}

export {};
