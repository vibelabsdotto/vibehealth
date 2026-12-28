import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { WebStandardStreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";
import { z } from "zod";
import type { Store } from "./database.ts";
import { type Day, type Mood, stages } from "./schema.ts";

const round = (value: number | undefined, digits = 0) => (value === undefined ? undefined : Number(value.toFixed(digits)));
const weather = (score: number | undefined) => (score === undefined ? undefined : score >= 67 ? "clear" : score >= 34 ? "haze" : "overcast");
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).describe("Calendar day as YYYY-MM-DD in the owner's time zone");

/** Read-only view for AI clients. Mood tools exist only while the owner tracks mood. */
export function createMcp(store: Store) {
  const zone = store.get("timeZone") ?? "UTC";
  const hasMood = store.get("moodEnabled") !== "false";
  const local = (time: number) => new Date(time * 1000).toLocaleString("sv-SE", { timeZone: zone }).slice(0, 16).replace(" ", "T");
  const today = () => local(Date.now() / 1000).slice(0, 10);

  /** Unix seconds of a local wall-clock time. */
  const instant = (day: string, time = "00:00") => {
    const guess = Date.parse(`${day}T${time}:00Z`) / 1000;
    const offset = (at: number) => Date.parse(`${new Date(at * 1000).toLocaleString("sv-SE", { timeZone: zone }).replace(" ", "T")}Z`) / 1000 - at;
    return guess - offset(guess - offset(guess));
  };
  const nextDay = (day: string, count = 1) => new Date(Date.parse(`${day}T12:00:00Z`) + count * 86_400_000).toISOString().slice(0, 10);

  const minutesIn = (night: NonNullable<Day["night"]>, stage: number) =>
    night.totals ? night.totals[stage]! : night.spans.filter((span) => span.stage === stage).reduce((sum, span) => sum + (span.end - span.start) / 60, 0);

  const sleep = (day: Day) => {
    if (!day.night) return undefined;
    const minutes = stages.map((_, index) => minutesIn(day.night!, index));
    const asleep = minutes[1]! + minutes[2]! + minutes[3]!;
    return {
      fell_asleep: local(day.night.start),
      woke_up: local(day.night.end),
      hours_asleep: round(asleep / 60, 2),
      ...(day.night.hasStages && { minutes: { awake: round(minutes[0]), rem: round(minutes[1]), light: round(minutes[2]), deep: round(minutes[3]) } }),
    };
  };

  const moodEntry = (mood: Mood) => ({
    at: local(mood.date),
    lightness: round(mood.lightness, 2),
    tension: round(mood.tension, 2),
    note: mood.note || undefined,
  });

  const summary = (day: Day) => ({
    date: day.key,
    vibe_check: day.score,
    hrv_ms: round(day.hrv),
    resting_heart_rate: round(day.restingRate),
    hours_asleep: sleep(day)?.hours_asleep,
    strain: round(day.strain, 1),
  });

  const answer = (data: Record<string, unknown>) => ({ content: [{ type: "text" as const, text: JSON.stringify(data) }], structuredContent: JSON.parse(JSON.stringify(data)) });
  const refuse = (text: string) => ({ content: [{ type: "text" as const, text }], isError: true });
  const readOnly = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false };

  const server = new McpServer({ name: "vibehealth", title: "VibeHealth", version: "1.0.0" }, {
    instructions: [
      "Health data of one person, measured by a WHOOP 4.0 strap and analysed by the VibeHealth app.",
      "vibe_check (0-100) compares last night with the person's own last 30 nights: 67 and above is clear, 34-66 haze, below 34 overcast. It is this app's own formula, not WHOOP's recovery score.",
      "strain runs from 0 to 21. A day begins when the person falls asleep the evening before.",
      "Days with source whoop_account come from WHOOP's own daily values and have no heart-rate curve.",
      hasMood ? "Mood entries: lightness 0 (heavy) to 1 (light), tension 0 (calm) to 1 (wired), often with a note in the person's own words." : "",
      "Missing fields were not measured. Do not guess them. This is not medical data.",
      `Times are local to ${zone}. Today is ${today()}.`,
    ].filter(Boolean).join("\n"),
  });

  server.registerTool("get_day", {
    title: "One day",
    description: `Everything about one day: vibe check with its reasons, sleep, HRV, resting heart rate, respiration, strain, zones, activities${hasMood ? ", mood and notes" : ""}. Without a date it returns the latest day.`,
    inputSchema: { date: date.optional() },
    annotations: readOnly,
  }, async ({ date }) => {
    const key = date ?? store.lastDay();
    const day = key ? store.days(key, key)[0] : undefined;
    if (!key || !day) return refuse(key ? `There is no data for ${key}. Available: ${JSON.stringify(store.span())}` : "The app has not synced any data yet.");
    const moods = hasMood ? store.moods(instant(key), instant(nextDay(key))) : [];
    return answer({
      ...summary(day),
      weather: weather(day.score),
      source: day.origin === "whoop" ? "whoop_account" : "strap",
      reasons: day.factors.map((factor) => ({
        kind: factor.kind, value: round(factor.value, 1), usual_range: factor.usual.map((bound) => round(bound, 1)),
        pulls: factor.effect > 0.05 ? "up" : factor.effect < -0.05 ? "down" : "neutral",
      })),
      sleep: sleep(day),
      respiration_per_minute: round(day.respiration, 1),
      minutes_in_heart_rate_zones_1_to_5: day.zones.length ? day.zones.map((zone) => round(zone)) : undefined,
      activities: day.activities.map((activity) => ({
        name: activity.name, start: local(activity.start), minutes: round((activity.end - activity.start) / 60),
        average_heart_rate: activity.averageRate, maximum_heart_rate: activity.maximumRate, strain: round(activity.strain, 1),
      })),
      ...(hasMood && { mood: moods.map(moodEntry) }),
    });
  });

  server.registerTool("get_days", {
    title: "Several days",
    description: "Daily values for a range of days, plus average, lowest and highest. Use it for trends, comparisons and patterns.",
    inputSchema: { from: date, to: date.optional().describe("Last day, today if left out") },
    annotations: readOnly,
  }, async ({ from, to }) => {
    const end = to ?? today();
    if (end < from) return refuse("`to` lies before `from`.");
    const days = store.days(from < nextDay(end, -732) ? nextDay(end, -732) : from, end).map(summary);
    const fields = ["vibe_check", "hrv_ms", "resting_heart_rate", "hours_asleep", "strain"] as const;
    const statistics = Object.fromEntries(fields.flatMap((field) => {
      const values = days.map((day) => day[field]).filter((value) => value !== undefined);
      return values.length ? [[field, {
        average: round(values.reduce((sum, value) => sum + value, 0) / values.length, 1),
        lowest: Math.min(...values), highest: Math.max(...values), days: values.length,
      }]] : [];
    }));
    return answer({ from, to: end, statistics, days, all_available_data: store.span() });
  });

  server.registerTool("get_sleep", {
    title: "One night",
    description: "One night in detail with every sleep phase. The date is the morning the person woke up.",
    inputSchema: { date: date.optional() },
    annotations: readOnly,
  }, async ({ date }) => {
    const key = date ?? store.lastDay();
    const day = key ? store.days(key, key)[0] : undefined;
    if (!day?.night) return refuse(`There is no sleep for ${key ?? "any day"}.`);
    return answer({
      date: key, ...sleep(day), hrv_ms: round(day.hrv), resting_heart_rate: round(day.restingRate), respiration_per_minute: round(day.respiration, 1),
      phases: day.night.hasStages ? day.night.spans.map((span) => ({ phase: stages[span.stage], start: local(span.start), minutes: round((span.end - span.start) / 60, 1) })) : undefined,
    });
  });

  server.registerTool("get_heart_rate", {
    title: "Heart rate",
    description: "Heart rate over time, averaged over intervals, with the lowest and highest value in each. Defaults to the whole day in 15-minute steps.",
    inputSchema: {
      date,
      from: z.string().regex(/^\d{2}:\d{2}$/).optional().describe("Start as HH:MM"),
      to: z.string().regex(/^\d{2}:\d{2}$/).optional().describe("End as HH:MM"),
      minutes: z.number().int().min(1).max(240).optional().describe("Length of one interval"),
    },
    annotations: readOnly,
  }, async ({ date, from, to, minutes = 15 }) => {
    const start = instant(date, from), end = to ? instant(date, to) : instant(nextDay(date));
    if (end <= start) return refuse("`to` lies before `from`.");
    const buckets = new Map<number, { sum: number; count: number; low: number; high: number }>();
    for (const minute of store.minutes(start, end)) {
      const slot = start + Math.floor((minute.time - start) / (minutes * 60)) * minutes * 60;
      const bucket = buckets.get(slot) ?? { sum: 0, count: 0, low: 999, high: 0 };
      bucket.sum += minute.rate / 10; bucket.count += 1; bucket.low = Math.min(bucket.low, minute.low); bucket.high = Math.max(bucket.high, minute.high);
      buckets.set(slot, bucket);
    }
    if (!buckets.size) return refuse(`There is no heart rate for ${date} in this time.`);
    return answer({
      date, interval_minutes: minutes,
      heart_rate: [...buckets].map(([slot, bucket]) => ({ at: local(slot).slice(11), average: round(bucket.sum / bucket.count), lowest: bucket.low, highest: bucket.high })),
    });
  });

  if (hasMood) {
    server.registerTool("get_moods", {
      title: "Mood and notes",
      description: "Mood entries with the person's notes, together with that day's vibe check. Can be filtered by a word in the note.",
      inputSchema: { from: date, to: date.optional().describe("Last day, today if left out"), contains: z.string().max(200).optional().describe("Word or phrase in the note") },
      annotations: readOnly,
    }, async ({ from, to, contains }) => {
      const end = to ?? today();
      const scores = new Map(store.days(from, end).map((day) => [day.key, day.score]));
      const entries = store.moods(instant(from), instant(nextDay(end)))
        .filter((mood) => !contains || mood.note.toLowerCase().includes(contains.toLowerCase()))
        .map((mood) => ({ ...moodEntry(mood), vibe_check_that_day: scores.get(local(mood.date).slice(0, 10)) }));
      return answer({ from, to: end, count: entries.length, entries: entries.slice(-400) });
    });
  }

  return server;
}

/** Stateless: every request gets its own server, nothing is kept between calls. */
export async function handleMcp(store: Store, request: Request) {
  const server = createMcp(store);
  const transport = new WebStandardStreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
  await server.connect(transport);
  return transport.handleRequest(request);
}
