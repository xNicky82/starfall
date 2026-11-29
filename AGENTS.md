# Working on Starfall (read first, humans and AIs alike)

More than one assistant works on this repo (Claude in the cloud, Grok on the Mac that installs to the phone). Leave the repo so the next one can pick up cold.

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
- `Starfall/Orbit/OrbitTabBar.swift`, `ProfileView.swift`, `DetailsSheet.swift`: UI layers.
- `Starfall/Model/`: Soul, Catalog (five colours: Creativity, Extroversion, Adventure, Drive, Depth), Store.
- Launch args for testing: `-seedDemo 1` (filled demo profile), `-orbitTab 0..3`.
- CI: `build.yml` compiles every push; `shots.yml` (run by hand) prints simulator screenshots of every scene into the log.

## Design rules (from the owner, don't break)
- Fonts: Nanum Myeongjo Bold for titles and names, Albert Sans for everything else (`Font.display`, `Font.app`).
- Never put subtitle or explainer text under a title.
- Copy: no em dashes, no exclamation points.
- The orb always exists in some form; it splits into options or becomes letters, it never lingers in the background.

## Handoff log
- 2026-11-29 (Grok): Settings (gear) has Play onboarding so you can re-run the story without erasing photo and bonds. Start over still wipes everything.
- 2026-11-29 (Claude): Age pit balls never pull into one mass (pit pairs only touch, drifting spots hold the shape). Story: arrow orb + 10s idle to leave name, letters only; age pit balls drift and meld like Friends; sex/status orb splits (no background orb); Know you: arrow orb, up to 10 interests, zoom out at max pull; Profile scrolls whole page, tap orb for photo; tab icons match the orb shapes. Added this file and the xcodeproj drift check.
