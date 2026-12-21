# Working on Starfall (read first, humans and AIs alike)

More than one assistant works on this repo (Claude in the cloud, Grok on the Mac that installs to the phone). Leave the repo so the next one can pick up cold.

**Read [DESIGN.md](DESIGN.md) before touching anything visible.** It's the bar for every screen, and it isn't optional. A feature that works but looks like a stock iOS screen is unfinished.

## Ground rules
- `main` is what goes on the phone. Do work on a branch, open a PR, merge when the Build check is green. Never force-push, never rewrite history on `main`.
- Pull before you start (`git pull`) and push when you stop. Small commits with messages that say what changed for the user.
- Don't rename, move or delete files, rewrite whole systems or change look/feel decisions unless asked. Fix what was asked, nothing else.
- After adding, removing or renaming any file, run `xcodegen generate` and commit `Starfall.xcodeproj` with it. CI fails if the committed project drifts from `project.yml`.
- Log what you did in **Handoff log** below (newest first, 1–3 lines).

## Install on the phone (Mac)
```sh
git pull
brew install xcodegen   # once
xcodegen generate
./scripts/device.sh     # or open Starfall.xcodeproj, pick the iPhone, Run
```
Signing uses your own Apple team in Xcode (Signing & Capabilities). Don't commit team IDs or certificates.

## Map
- `Starfall/Orbit/Orbit.swift`: app state (@Observable), tabs, profile scroll pinning.
- `Starfall/Orbit/OrbEngine.swift`: orb physics (springs, homes, metaball pairs).
- `Starfall/Orbit/Story.swift`: onboarding story (orb → name letters → age pit → sex → status → colours → know you → contacts). Launch arg `-storyStage N` jumps to a scene.
- `Starfall/Orbit/Orbit.metal`: field, tab orb and tab icon shaders.
- `Starfall/Orbit/OrbitTabBar.swift`, `ProfileView.swift` (Profile page, `ProfileOrb`), `DetailsSheet.swift` (Settings), `OrbitCard.swift` (person cards, `SoloOrb`, `PairOrbs`), `OrbitLayers.swift` (Friends, Inbox): UI layers.
- `Starfall/Hardware/OUILink.swift`: Bluetooth link to the OUI (pair, reconnect, nearby OUIs, scores). `Starfall/Orbit/OUIPairSheet.swift`: the pairing sheet.
- `firmware/oui`: OUI firmware for the ESP32 DevKit V1 (PlatformIO). `firmware.yml` compiles it on every change. The Bluetooth layout lives in docs/HARDWARE.md; change the app and the firmware together.
- `server/`: the Starfall server on Vercel (Postgres on Neon). Phone sign-in (Twilio Verify), profiles, usernames, friends, invite links (`/i/CODE` opens `starfall://invite/CODE`), contacts by hashed number, presence (OUI tokens first, rough location as backup), chats and APNs push. All endpoints are in `server/lib/routes.ts`; `npm test` runs them end to end on an embedded Postgres. Secrets live only in Vercel environment variables, never in the repo.
- `Starfall/Net/`: the app's side of it. `API.swift` (calls, Keychain token, server models), `Session.swift` (signing in, your profile), `Social.swift` (friends, nearby, threads, polling, push). `SignInView.swift` and `AddFriendsSheet.swift` are the screens.
- The app only shows real people now. `-seedDemo 1` still runs the made-up field without an account, for screenshots.
- Screenshot launch args: `-openCard 1`, `-openThread 1`, `-openSettings 1`.
- `Starfall/Model/`: Soul, Catalog (five colours: Creativity, Extroversion, Adventure, Drive, Depth), Store.
- Launch args for testing: `-seedDemo 1` (filled demo profile), `-orbitTab 0..3`.
- CI: `build.yml` compiles every push; `shots.yml` (run by hand) prints simulator screenshots of every scene into the log.

## Design rules
All in [DESIGN.md](DESIGN.md). The short version: one orb that always exists, Nanum Myeongjo for titles and Albert Sans for the rest, no subtitles under titles, no em dashes or exclamation points, no stock Forms or Lists, and the studio artifact is the reference.

## Handoff log
- 2026-12-21: Message APNs alerts use sender, friend distance (both fixes within five minutes) and preview. Taps open the signed-in thread. Production requires APNS_KEY, APNS_KEY_ID and APNS_TEAM_ID on Vercel. No studio screens changed.
- 2026-12-18 (Claude): Friends no longer go blank. The app only sends a finished, named soul (Store.sync), restores your profile from the server when the phone lost it, and resends it on launch. Souls decode leniently (Soul/Basics init(from:)), friends are cached on the phone and keep their last name and colours if the server sends a blank. The server ignores a blank name or empty soul over a real one and falls back to the orb's name.
- 2026-12-13 (Claude): The phone now hears OUI adverts itself (OUILink.listen, foreground), so the test friend's board shows on Home and in its sheet without a second board of your own relaying it.
- 2026-12-13 (Claude): Compass accuracy. `Starfall/Net/Compass.swift` reads the fused motion attitude (true north) and points with the top edge when flat, the back camera when upright. Friends are placed from the server's distance and bearing, then re-aimed locally as you walk; Home asks for navigation-grade fixes. Firmware 2: friends list (0008), signal at 1 m in the adverts, Kalman-smoothed RSSI, friends reported every 300 ms, friend greeting and a heartbeat that follows the nearest friend. Friends see each other's OUI token. The test friend OUI shows on Home with distance from signal and direction from turning on the spot. No dot grid, half the orb shadow, bigger Home fields on the screen edges.
- 2026-12-10 (Claude): Friends compass on Home. Location is always on for now (Always permission; live with the compass while open, significant changes in the background). The server keeps precise positions but only ever sends friends a distance and a bearing (presence `friends`), strangers still get a band. Home puts each friend with a location around you in their real direction, turning with the phone, with the distance on their label. The + (Add friends) sits on every tab. Privacy controls still to come.
- 2026-12-09 (Claude): Real people. Phone number sign-in, then the story, then a username. Friends come from the server (Friends + adds by @username, invite link, contacts, or bumping OUIs); Home shows people whose OUI is near, with rough location as a backup; chats are real with push. Settings has the account (sign out, delete). Know you pills are tapped through the field gesture. TestFlight signs normally again now that a device is registered.
- 2026-11-29 (Claude): "What's your name" with all caps letters, and a fresh letter fades into the ring where one was taken. Status options in one row. Page titles 34pt and a little lower. Age pit balls lean into each other when they touch. Friends rings are organic (similar friends bunch up). Settings > Developer > Test friend OUI hands a second board to a pretend friend (name + five colour sliders); their orb on Friends comes in as the boards get closer. OUIs blink faster the closer another OUI is, with or without the app. Studio still uses even spacing on the Friends rings.
- 2026-11-29 (Claude): OUI. Settings has Pair with OUI (sheet with your OUI as an orb, tap to pair), then shows its name, connection, OUIs nearby and Forget. The app reconnects on launch and in the background, toasts when another OUI is near, and sends meeting cues to the OUI. Firmware in firmware/oui (flash with `pio run -t upload`).
- 2026-11-29 (Claude): Profile is a real scrolling page (your orb is drawn inside the page with the field's own shader, so nothing hangs behind the content). Your photo shows on your orb on every tab. Person cards, your card and the Inbox now match the studio (orb heads, close or wider circle, pair tiles you hold to introduce, notes to yourself, read receipts). Settings rebuilt in the app's own style, with Play onboarding kept. Added DESIGN.md.
- 2026-11-29 (Grok): Settings (gear) has Play onboarding so you can re-run the story without erasing photo and bonds. Start over still wipes everything.
- 2026-11-29 (Claude): Age pit balls never pull into one mass (pit pairs only touch, drifting spots hold the shape). Story: arrow orb + 10s idle to leave name, letters only; age pit balls drift and meld like Friends; sex/status orb splits (no background orb); Know you: arrow orb, up to 10 interests, zoom out at max pull; Profile scrolls whole page, tap orb for photo; tab icons match the orb shapes. Added this file and the xcodeproj drift check.
