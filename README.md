# VibeHealth

Your WHOOP 4.0 without the WHOOP app. A native iPhone app talks to the strap directly over Bluetooth and turns its raw data into recovery, sleep, strain, stress and every biomarker. A small server of your own keeps a copy, and an MCP endpoint lets your AI read it.

![Today on a green day, sleep stages, today on a yellow day, the journal with a vibe for every day, one vibe up close](docs/app.png)

*All pictures show sample data.*

- **No subscription, no WHOOP cloud.** Everything is worked out on the iPhone.
- **The day at a glance.** Your stress is the skyline of the day, blue, green and orange, under a sun in the colour of your recovery. In the evening it tells you when to turn the lights off.
- **An alarm that sets itself.** The sleep plan says when to turn the lights off, for your own rhythm or for a fixed time. In the morning the strap vibrates and the iPhone rings, even in silent mode. One tap skips tomorrow.
- **Sleep mode.** The third way to be woken, next to your rhythm and a fixed time. Tap **Sleep now** and the alarm waits until you have had the sleep you need. It moves along during the night when you fall asleep later or lie awake. If you forget to tap, your usual time wakes you.
- **Better or worse than usual.** Every value is measured against your own last 30 days.
- **Your vibe.** You drag a pearl to how you feel and write down three things you are grateful for. When you save, the day flows into it and it becomes a small being of its own: recovery is its colour, stress its edge, sleep its eyes, your mood how it looks at you. It opens them, looks at where you let the pearl go, and then at you. No two days look alike. The journal can be switched off, then it appears nowhere.
- **German and English.**

## What it measures

| | From the strap | How |
| --- | --- | --- |
| Heart rate, HRV, resting heart rate, respiration | yes | beats and beat intervals, HRV as RMSSD during sleep |
| Sleep and its stages | yes | estimated from heart rate, movement and how closely the heart follows the breath, naps too. You can correct the times by hand, and everything that follows from the night is worked out again |
| Recovery | after 4 nights | HRV, resting heart rate and sleep against your own baseline, calibrated on real WHOOP values, about six points off on average |
| Strain, zones, calories | yes | heart rate reserve on a scale from 0 to 21 |
| Stress | yes | heart rate above resting without what walking adds, from 0 to 3 |
| Activities | yes | twelve minutes of steady walking, or ten of real effort. The strap does not know the sport, you tap its name |
| Skin temperature | approximate | deviation from your usual |
| Blood oxygen | yes | the strap measures it about every twenty minutes, the night's average counts |
| Steps | yes | the strap's own counter, brought down to what was counted aloud, or the iPhone's if that is higher |

VibeHealth is not a medical device.

## Connect a strap

1. Close the WHOOP app completely, and NOOP if you use it. The strap talks to one app at a time.
2. Wear the strap or hold it next to the iPhone, open VibeHealth and tap **Connect strap**.
3. Confirm the pairing if iOS asks. Your pulse appears within seconds, and the strap hands over the days it has stored.

The strap remembers the days it was away from its phone. The app fetches them in the background, stores them first and only then tells the strap to let them go.

<a id="whoop-history"></a>

### WHOOP history

A strap that spent months in a drawer hands over its old memory first, which takes hours. The app asks whether you want it. It is usually better to let it go and to bring your past days from your WHOOP account, where they are already analysed:

1. Install [whoop-cli](https://github.com/TomasWard1/whoop-cli), sign in and run `whoop api sync`. It stores your history in a local database.
2. Send it to your own VibeHealth server:

   ```sh
   cd server && bun install
   SETUP_CODE=… bun scripts/import-whoop.ts ~/.local/share/whoop-cli/whoop.db https://health.example.com
   ```

3. Sign in to that server in the app under **Settings → Backup and AI**. The days appear in the app and count as the baseline for your recovery.

## Build the app

You need a Mac with Xcode 27 and an iPhone with iOS 27.

```sh
brew install xcodegen
xcodebuild -downloadComponent MetalToolchain
cd ios && xcodegen && open VibeHealth.xcodeproj
```

Set your own team and bundle identifiers in `project.yml`, then run it on your iPhone. Bluetooth does not work in the simulator, but **Look around first** opens the app with sample data. In debug builds `-scenario <name>` opens states that are hard to reach by hand, see [Scenario.swift](ios/App/Sample/Scenario.swift).

`ios/scripts/testflight.sh` archives, uploads and waits for TestFlight. `ios/scripts/translate.py` collects new strings for the English half.

| Folder | What is in it |
| --- | --- |
| `App/Band` | Bluetooth, frames and checksums, the transfer of the strap's memory |
| `App/Analysis` | sleep, recovery, strain and stress from raw data |
| `App/Data` | database, server sync, app model |
| `App/Design`, `App/Screens` | everything you see |
| `Widget` | home and lock screen widgets |

## Host the server

A single container with SQLite, no other services.

```sh
docker build -t vibehealth server
SETUP_CODE=$(openssl rand -hex 16) && echo $SETUP_CODE   # you type this into the app once
docker run -d -p 3000:3000 -v vibehealth:/data \
  -e PUBLIC_URL=https://health.example.com \
  -e SETUP_CODE=$SETUP_CODE \
  vibehealth
```

| Variable | |
| --- | --- |
| `PUBLIC_URL` | the address with https, needed for sign-in |
| `SETUP_CODE` | a long secret that signs in your own app |
| `APPLE_BUNDLE_ID` | only if you changed the app's identifier |

Put it behind a proxy with TLS, Coolify and similar tools do that for you. In the app open **Settings → Backup and AI**, enter your address and the setup code. If you build with your own Apple team, **Sign in with Apple** works as well. The first Apple account to sign in owns the server, all others are turned away.

Nothing can be read without signing in. The app gets its own token, AI clients go through OAuth 2.1 with PKCE and need a one-time code from your iPhone. Only hashes of tokens are stored.

```sh
cd server
bun install && bun test
SETUP_CODE=… bun scripts/check-live.ts https://health.example.com
```

The last line checks a running server from the outside: every door is closed without signing in, then it connects like an AI client and calls every tool.

### Watch the strap live

Turn on "Live view" in the app's settings, then read along on your computer. Every packet between app and strap appears within about two seconds, decoded as far as it is understood. `--raw` adds the bytes.

What the strap measured in the last three days while nobody read along is handed in as well, one line a minute with every second in it.

```sh
SETUP_CODE=… bun scripts/strap-live.ts https://health.example.com
```

The server keeps the last 300,000 lines, `--since 0` starts with the oldest one. The strap's answer that holds its keys never leaves the iPhone.

## Connect your AI

The MCP endpoint is `https://health.example.com/mcp`.

1. In Claude open **Settings → Connectors → Add custom connector** and paste the address. ChatGPT and others work alike.
2. A page of your server asks for a code. The app shows it under **Settings → Backup and AI → Connect your AI**.
3. Ask away: *How did I sleep this week? On which days was I in a good mood, and what did they have in common?*

For Claude Code:

```sh
claude mcp add --transport http vibehealth https://health.example.com/mcp
```

Clients that only know a bearer token get a fixed key from the same page in the app.

| Tool | |
| --- | --- |
| `get_day` | everything about one day |
| `get_days` | a range with average, lowest and highest |
| `get_sleep` | one night with its stages |
| `get_heart_rate` | heart rate over time |
| `get_moods` | mood, gratitude and notes, not there while the journal is switched off |

## Credits

VibeHealth would not exist without the people who worked out how the strap talks:

- [NOOP](https://github.com/ryanbr/noop) and its contributors, for the open WHOOP companion app and the detailed protocol documentation this project relies on.
- [OpenStrap](https://github.com/OpenStrap/protocol), for finding the step counter and the skin temperature in the strap's records.
- [my-whoop](https://github.com/johnmiddleton12/my-whoop) by johnmiddleton12, for the original WHOOP 4.0 Bluetooth work that NOOP builds on.

VibeHealth is written from scratch. It uses the documented protocol facts, not NOOP's code, design or assets.

VibeHealth is an independent project and is not affiliated with WHOOP, Inc.

## License

[MIT](LICENSE)
