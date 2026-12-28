import { createApp } from "./app.ts";
import { openStore } from "./database.ts";

const { PUBLIC_URL, SETUP_CODE, APPLE_BUNDLE_ID = "to.vibelabs.vibehealth", DATA_DIR = "./data", PORT = "3000" } = process.env;
if (!PUBLIC_URL) throw new Error("PUBLIC_URL is missing, for example https://health.example.com");
if (SETUP_CODE && SETUP_CODE.length < 20) throw new Error("SETUP_CODE needs at least 20 characters.");

const app = createApp(openStore(`${DATA_DIR}/vibehealth.sqlite`), { publicUrl: PUBLIC_URL, setupCode: SETUP_CODE || undefined, appleAudience: APPLE_BUNDLE_ID });
const server = Bun.serve({ port: Number(PORT), fetch: app.fetch, idleTimeout: 60 });
console.log(`VibeHealth server on port ${server.port}`);
