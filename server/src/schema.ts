import { z } from "zod";

const seconds = z.number().finite().min(0).max(4_102_444_800);
const key = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);

export const stages = ["awake", "rem", "light", "deep"] as const;

const night = z.object({
  start: seconds,
  end: seconds,
  /** Stage numbers follow the order of `stages`. */
  spans: z.array(z.object({ stage: z.number().int().min(0).max(3), start: seconds, end: seconds })).max(2000),
  hasStages: z.boolean(),
  totals: z.array(z.number()).length(4).optional(),
  wakeups: z.number().int().optional(),
});

export const daySchema = z.object({
  key,
  origin: z.enum(["strap", "whoop"]).default("strap"),
  score: z.number().int().min(0).max(100).optional(),
  night: night.optional(),
  /** Times the person set by hand, and the night as it was before. */
  sleepEdit: z.object({ start: seconds, end: seconds, before: night.optional() }).optional(),
  naps: z.array(z.object({ start: seconds, end: seconds })).max(50).optional(),
  hrv: z.number().optional(),
  restingRate: z.number().optional(),
  respiration: z.number().optional(),
  spo2: z.number().min(0).max(100).optional(),
  /** °C, only known for days from the WHOOP account. `skinRaw` is the strap's bare sensor value. */
  skinTemperature: z.number().optional(),
  skinRaw: z.number().optional(),
  skinDeviation: z.number().optional(),
  /** Minutes */
  sleepNeed: z.object({ base: z.number(), debt: z.number(), strain: z.number() }).optional(),
  sleepPerformance: z.number().min(0).max(100).optional(),
  consistency: z.number().min(0).max(100).optional(),
  energy: z.number().min(0).optional(),
  steps: z.number().int().min(0).optional(),
  /** The two counters behind `steps`, as they are. */
  bandSteps: z.number().int().min(0).optional(),
  phoneSteps: z.number().int().min(0).optional(),
  stress: z.number().min(0).max(3).optional(),
  averageRate: z.number().optional(),
  peakRate: z.number().optional(),
  strain: z.number().min(0).max(21).optional(),
  zones: z.array(z.number()).max(5).default([]),
  activities: z.array(z.object({
    start: seconds, end: seconds, averageRate: z.number(), maximumRate: z.number(), strain: z.number(), name: z.string().max(80).optional(),
  })).max(200).default([]),
  factors: z.array(z.object({
    kind: z.enum(["hrv", "restingRate", "sleep"]), value: z.number(), usual: z.tuple([z.number(), z.number()]), effect: z.number(),
  })).max(10).default([]),
  baselineNights: z.number().int().default(0),
  curve: z.object({ start: z.number(), values: z.array(z.number().int().min(0).max(255)).max(400), walking: z.array(z.number().int().min(0).max(255)).max(400).optional() }),
  maximumRate: z.number().optional(),
});

/** `[time, average × 10, lowest, highest]` */
const minute = z.tuple([seconds, z.number().int().min(0).max(3000), z.number().int().min(0).max(300), z.number().int().min(0).max(300)]);

export const moodSchema = z.object({
  id: z.uuid().transform((id) => id.toUpperCase()),
  date: seconds,
  lightness: z.number().min(0).max(1),
  tension: z.number().min(0).max(1),
  note: z.string().max(10_000),
  /** Up to three things the person is grateful for. */
  gratitude: z.array(z.string().max(1000)).max(3).default([]),
  deleted: z.boolean(),
  updated: seconds,
});

export const uploadSchema = z.object({
  days: z.array(daySchema).max(500),
  minutes: z.array(minute).max(5000),
  moods: z.array(moodSchema).max(1000),
  moodEnabled: z.boolean().optional(),
  /** What happened between iPhone and strap, without measurements. Only for the log. */
  diary: z.array(z.string().max(400)).max(100).default([]),
  timeZone: z.string().max(64).optional(),
});

export type Day = z.infer<typeof daySchema>;
export type Minute = z.infer<typeof minute>;
export type Mood = z.infer<typeof moodSchema>;
