import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";
import { dirname } from "node:path";
import type { Day, Minute, Mood } from "./schema.ts";

export type Store = ReturnType<typeof openStore>;

const asleep = ({ night }: Day) => !night ? 0
  : night.totals ? night.totals[1]! + night.totals[2]! + night.totals[3]!
  : night.spans.reduce((sum, span) => sum + (span.stage ? (span.end - span.start) / 60 : 0), 0);

/** What the strap recorded counts more than the values of the WHOOP account, unless it only saw part of the day. A night set by hand always counts. */
const replaces = (next: Day, old: Day) => {
  if (next.origin === old.origin) return true;
  const [strap, account] = next.origin === "strap" ? [next, old] : [old, next];
  const isWhole = !!strap.sleepEdit || (!!strap.night && asleep(strap) >= 0.8 * asleep(account));
  return isWhole === (next.origin === "strap");
};

/** One server, one person. Every row belongs to the owner of this instance. */
export function openStore(path: string) {
  if (path !== ":memory:") mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path, { create: true, strict: true });
  db.exec("PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000; PRAGMA secure_delete = ON;");
  db.exec(`
    CREATE TABLE IF NOT EXISTS setting (key TEXT PRIMARY KEY, value TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS day (key TEXT PRIMARY KEY, body TEXT NOT NULL, revision INTEGER NOT NULL, device TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS minute (
      time INTEGER PRIMARY KEY, rate INTEGER NOT NULL, low INTEGER NOT NULL, high INTEGER NOT NULL,
      revision INTEGER NOT NULL, device TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS mood (id TEXT PRIMARY KEY, date REAL NOT NULL, body TEXT NOT NULL, updated REAL NOT NULL,
      deleted INTEGER NOT NULL, revision INTEGER NOT NULL, device TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS day_revision ON day (revision);
    CREATE INDEX IF NOT EXISTS minute_revision ON minute (revision);
    CREATE INDEX IF NOT EXISTS mood_revision ON mood (revision);
    CREATE TABLE IF NOT EXISTS client (id TEXT PRIMARY KEY, name TEXT NOT NULL, redirects TEXT NOT NULL, created REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS grant_ (
      id TEXT PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL, client TEXT, created REAL NOT NULL, used REAL
    );
    CREATE TABLE IF NOT EXISTS token (
      hash TEXT PRIMARY KEY, grant_id TEXT NOT NULL REFERENCES grant_ (id), kind TEXT NOT NULL, expires REAL
    );
    CREATE TABLE IF NOT EXISTS strap_line (id INTEGER PRIMARY KEY AUTOINCREMENT, line TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS code (hash TEXT PRIMARY KEY, kind TEXT NOT NULL, body TEXT NOT NULL, expires REAL NOT NULL);
  `);

  const get = (key: string) => db.query<{ value: string }, [string]>("SELECT value FROM setting WHERE key = ?").get(key)?.value;
  const set = (key: string, value: string) =>
    void db.query("INSERT INTO setting VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value").run(key, value);

  const nextRevision = () => {
    const revision = Number(get("revision") ?? 0) + 1;
    set("revision", String(revision));
    return revision;
  };

  const readDay = (row: { body: string }) => JSON.parse(row.body) as Day;
  const readMood = (row: { body: string }) => JSON.parse(row.body) as Mood;

  return {
    db,
    get,
    set,

    save: db.transaction((device: string, days: Day[], minutes: Minute[], moods: Mood[]) => {
      if (!days.length && !minutes.length && !moods.length) return;
      const revision = nextRevision();
      const known = db.query<{ body: string }, [string]>("SELECT body FROM day WHERE key = ?");
      const putDay = db.query("INSERT INTO day VALUES (?, ?, ?, ?) ON CONFLICT (key) DO UPDATE SET body = excluded.body, revision = excluded.revision, device = excluded.device");
      for (const day of days) {
        const old = known.get(day.key);
        if (old && !replaces(day, readDay(old))) continue;
        putDay.run(day.key, JSON.stringify(day), revision, device);
      }
      const putMinute = db.query("INSERT INTO minute VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (time) DO UPDATE SET rate = excluded.rate, low = excluded.low, high = excluded.high, revision = excluded.revision, device = excluded.device");
      for (const [time, rate, low, high] of minutes) putMinute.run(time, rate, low, high, revision, device);
      const putMood = db.query("INSERT INTO mood VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET date = excluded.date, body = excluded.body, updated = excluded.updated, deleted = excluded.deleted, revision = excluded.revision, device = excluded.device WHERE excluded.updated >= mood.updated");
      for (const mood of moods) {
        // A deleted entry leaves nothing but the fact that it is gone.
        const body = mood.deleted ? { ...mood, note: "", gratitude: [], lightness: 0, tension: 0 } : mood;
        putMood.run(mood.id, mood.date, JSON.stringify(body), mood.updated, mood.deleted ? 1 : 0, revision, device);
      }
    }),

    /** Everything other devices have added since `cursor`, in portions. */
    changes(device: string, cursor: number, limit = 5000) {
      const end = Number(get("revision") ?? 0);
      const minutes = db.query<{ time: number; rate: number; low: number; high: number; revision: number }, [number, string, number]>(
        "SELECT * FROM minute WHERE revision > ? AND device <> ? ORDER BY revision, time LIMIT ?").all(cursor, device, limit + 1);
      let through = end;
      let page = minutes;
      if (minutes.length > limit) {
        // Cut at a revision boundary. A single upload never holds more than one portion.
        const last = minutes[limit]!.revision;
        page = minutes.filter((minute) => minute.revision < last);
        through = last - 1;
      }
      const range: [number, number, string] = [cursor, through, device];
      return {
        days: db.query<{ body: string }, [number, number, string]>("SELECT body FROM day WHERE revision > ? AND revision <= ? AND device <> ? ORDER BY key").all(...range).map(readDay),
        moods: db.query<{ body: string }, [number, number, string]>("SELECT body FROM mood WHERE revision > ? AND revision <= ? AND device <> ? ORDER BY date").all(...range).map(readMood),
        minutes: page.map(({ time, rate, low, high }) => [time, rate, low, high] as Minute),
        cursor: through,
        isComplete: through === end,
      };
    },

    days: (from: string, to: string) =>
      db.query<{ body: string }, [string, string]>("SELECT body FROM day WHERE key BETWEEN ? AND ? ORDER BY key").all(from, to).map(readDay),
    lastDay: () => db.query<{ key: string }, []>("SELECT key FROM day ORDER BY key DESC LIMIT 1").get()?.key,
    span: () => db.query<{ first: string | null; last: string | null; count: number }, []>("SELECT MIN(key) first, MAX(key) last, COUNT(*) count FROM day").get()!,
    minutes: (from: number, to: number) =>
      db.query<{ time: number; rate: number; low: number; high: number }, [number, number]>("SELECT time, rate, low, high FROM minute WHERE time >= ? AND time < ? ORDER BY time").all(from, to),
    moods: (from: number, to: number) =>
      db.query<{ body: string }, [number, number]>("SELECT body FROM mood WHERE deleted = 0 AND date >= ? AND date < ? ORDER BY date").all(from, to).map(readMood),

    /** What passes between app and strap, while the app is told to show it. Only the last few days stay. */
    addLines: db.transaction((lines: string[]) => {
      const put = db.query("INSERT INTO strap_line (line) VALUES (?)");
      for (const line of lines) put.run(line);
      db.exec("DELETE FROM strap_line WHERE id <= (SELECT MAX(id) FROM strap_line) - 300000");
    }),
    lines: (since: number, limit = 2000) =>
      db.query<{ id: number; line: string }, [number, number]>("SELECT id, line FROM strap_line WHERE id > ? ORDER BY id LIMIT ?").all(since, limit),
    lastLine: () => db.query<{ id: number | null }, []>("SELECT MAX(id) id FROM strap_line").get()?.id ?? 0,

    erase: db.transaction(() => {
      for (const table of ["strap_line", "token", "grant_", "code", "client", "mood", "minute", "day", "setting"]) db.exec(`DELETE FROM ${table}`);
    }),
  };
}
