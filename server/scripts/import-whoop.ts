/**
 * Brings past days from your WHOOP account to your VibeHealth server.
 * Reads the local database of whoop-cli (github.com/TomasWard1/whoop-cli) after `whoop api sync`.
 *
 *   SETUP_CODE=… bun scripts/import-whoop.ts ~/.local/share/whoop-cli/whoop.db https://health.example.com
 */
import { Database } from "bun:sqlite";
import { type Day, daySchema } from "../src/schema.ts";

const [file, server, only] = process.argv.slice(2);
const code = process.env.SETUP_CODE;
if (!file || !server || !code) throw new Error("Usage: SETUP_CODE=… bun scripts/import-whoop.ts <whoop.db> <server> [YYYY-MM-DD]");

const seconds = (text: string) => Date.parse(text) / 1000;
/** Local calendar day, `offset` like +02:00. */
const localDay = (time: number, offset: string) => {
  const [, sign, hours, minutes] = offset.match(/^([+-])(\d{2}):(\d{2})$/) ?? [, "+", "00", "00"];
  return new Date((time + (sign === "-" ? -1 : 1) * (Number(hours) * 3600 + Number(minutes) * 60)) * 1000).toISOString().slice(0, 10);
};

const db = new Database(file, { readonly: true });
const days = new Map<string, Day>();

for (const { raw_json } of db.query<{ raw_json: string }, []>("SELECT raw_json FROM imported_cycles WHERE raw_json IS NOT NULL ORDER BY day").all()) {
  const { cycle, recovery, sleep } = JSON.parse(raw_json);
  const start = seconds(sleep?.start ?? cycle.start);
  const end = sleep ? seconds(sleep.end) : start + 12 * 3600;
  const key = localDay(end, (sleep ?? cycle).timezone_offset);
  const stages = sleep?.score?.stage_summary;
  const minutes = (value: number) => value / 60_000;
  const need = sleep?.score?.sleep_needed;
  const whole = (value?: number) => (value === undefined || value === null ? undefined : Math.round(value));
  days.set(key, daySchema.parse({
    key,
    origin: "whoop",
    score: whole(recovery?.score?.recovery_score),
    spo2: recovery?.score?.spo2_percentage ?? undefined,
    skinTemperature: recovery?.score?.skin_temp_celsius ?? undefined,
    sleepPerformance: sleep?.score?.sleep_performance_percentage ?? undefined,
    consistency: sleep?.score?.sleep_consistency_percentage ?? undefined,
    sleepNeed: need && {
      base: minutes(need.baseline_milli + need.need_from_recent_nap_milli), debt: minutes(need.need_from_sleep_debt_milli), strain: minutes(need.need_from_recent_strain_milli),
    },
    energy: cycle.score?.kilojoule === undefined ? undefined : cycle.score.kilojoule / 4.184,
    steps: whole(cycle.step_count),
    averageRate: cycle.score?.average_heart_rate,
    peakRate: cycle.score?.max_heart_rate,
    hrv: recovery?.score?.hrv_rmssd_milli,
    restingRate: recovery?.score?.resting_heart_rate,
    respiration: sleep?.score?.respiratory_rate,
    strain: cycle.score?.strain,
    night: stages && {
      start, end, spans: [], hasStages: true,
      totals: [stages.total_awake_time_milli, stages.total_rem_sleep_time_milli, stages.total_light_sleep_time_milli, stages.total_slow_wave_sleep_time_milli].map(minutes),
      wakeups: whole(stages.disturbance_count),
    },
    curve: { start, values: [] },
  }));
}

for (const { raw_json } of db.query<{ raw_json: string }, []>("SELECT raw_json FROM workouts WHERE raw_json IS NOT NULL ORDER BY start_ts").all()) {
  const workout = JSON.parse(raw_json);
  const day = days.get(localDay(seconds(workout.start), workout.timezone_offset));
  if (!day || !workout.score) continue;
  day.activities.push({
    start: seconds(workout.start), end: seconds(workout.end), name: workout.sport_name,
    averageRate: workout.score.average_heart_rate, maximumRate: workout.score.max_heart_rate, strain: workout.score.strain,
  });
  const zones = workout.score.zone_durations;
  day.zones = ["one", "two", "three", "four", "five"].map((zone, index) => (day.zones[index] ?? 0) + Math.round((zones?.[`zone_${zone}_milli`] ?? 0) / 60_000));
}

const call = async (method: string, path: string, body: unknown, token = "") => {
  const answer = await fetch(new URL(path, server), {
    method, headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` }, body: body ? JSON.stringify(body) : undefined,
  });
  if (!answer.ok) throw new Error(`${path}: ${answer.status} ${await answer.text()}`);
  return answer.json();
};

const { token } = (await call("POST", "/api/session/code", { code, device: "WHOOP-Import" })) as { token: string };
const all = [...days.values()].filter((day) => !only || day.key === only);
for (let index = 0; index < all.length; index += 200) await call("POST", "/api/sync", { days: all.slice(index, index + 200), minutes: [], moods: [] }, token);
await call("DELETE", "/api/session", undefined, token);
console.log(`${all.length} days sent.`);
