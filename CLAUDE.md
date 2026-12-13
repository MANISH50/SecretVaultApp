# Project memory

## Games in this repo
- **SkyCadet** (`Games/SkyCadet/`): a beginner-friendly Android airliner flight sim. Most of this file is about SkyCadet.
- **RotorCadet** (`Games/RotorCadet/`): a beginner-friendly Android helicopter sim with realistic physics, real art and cloud packs.
  - Read `Games/RotorCadet/HANDOFF.md` first.
  - Workflow: `.github/workflows/rotorcadet-android.yml`. Artifact: **RotorCadet-debug-apk**.
  - Rules that differ from SkyCadet:
    - "everything procedural" is for SkyCadet only;
    - RotorCadet art is CC0 or our own (Blender scripts in `tools/blender/`), and every third-party file is listed in `assets/sources.json`;
    - art ships in packs on GitHub Releases (`rotorcadet-packs-dev`), never in the APK;
    - packs carry no code;
    - to ship changed art, raise the pack version in `dlc/<id>/pack.json`;
    - Full unlock product: `full_rotor`.
  - The same working rules, definition of done and branch apply.

# SkyCadet

This repo holds **SkyCadet** (`Games/SkyCadet/`), a beginner-friendly Android airliner flight sim.

**Tech stack:**
- Godot 4.3 and GDScript only.
- Everything is procedural: no imported models, textures or sounds.
- Every instruction is written in plain English.

Read these before starting work:
- `Games/SkyCadet/HANDOFF.md`: where every system lives, local commands and gotchas.
- `Games/SkyCadet/README.md`: what each feature does, as version sections (v2 … v4.12).
- `Games/SkyCadet/QA_REPORT.md`: the last full QA round, its fix status and the items still open.

## Working rules
- **Branch:** develop and push on the branch this session names. Earlier work used `ccr-bf2da875-ax0l4b`. Open a PR only when asked.
- **Commit messages:** end every one with the attribution lines that the session supplies. Never put model names anywhere else: not in code, comments, docs or other commits.
- **Privacy:** keep the owner's personal details (email and so on) out of code, commits and external requests.
- **Definition of done:** a change is finished only when all four hold:
  1. the related unit tests pass;
  2. the play-through harness runs pass;
  3. README/HANDOFF are updated;
  4. it is committed and pushed, and the GitHub Actions run is green.

  Give the user the Actions run link. It carries the APK.
- **Ask first:** the user likes to approve big changes. When asked to "test independently", use subagents to test and report first; fix only after the user says yes.

## Build and delivery (CI)
The workflow is `.github/workflows/skycadet-android.yml`. Its jobs:
- `test`: the full suite, about 25–30 min.
- `android`: debug APK, artifact **SkyCadet-debug-apk**.
- `billing-plugin`: builds GodotGooglePlayBilling 2.0.0 from source into `.aar` files.
- `play-release`: signed AAB, artifact **SkyCadet-play-aab**.
  - It uses the secrets `SKYCADET_KEYSTORE_BASE64`, `SKYCADET_KEY_ALIAS` and `SKYCADET_KEY_PASSWORD`.
  - Without them it signs with a throwaway key and names the file `*-TEST-SIGNED.aab`.

Gotchas:
- Artifacts can't be downloaded inside a cloud session: the blob storage host is blocked. Send the user the run page link instead.
- There's no automatic upload to Google Play yet. It would need a service-account key as a secret.

## Local setup (cloud container)
```
mkdir -p ~/godot && cd ~/godot
curl -sL -o g.zip https://github.com/godotengine/godot/releases/download/4.3-stable/Godot_v4.3-stable_linux.x86_64.zip && unzip -oq g.zip
G=~/godot/Godot_v4.3-stable_linux.x86_64
cd Games/SkyCadet && $G --headless --import --path .
```
Commands:
- **Compile check:** `$G --headless --path . res://tests/check_scripts.tscn`. Its "failed: game_state.gd / store.gd" result is a known false positive.
- **Selected tests:** `ONLY=test_a,test_b $G --headless --path . res://tests/run_tests.tscn > log 2>&1`. Always write to a file, because a parse error makes the run hang silently.
- **Full suite:** leave it to CI; it takes too long locally.
- **Log noise:** ignore `Parameter "m" is null` and `mesh_get_surface_count` spam.

## Play-through harnesses (`Games/SkyCadet/tests/qa/`)
The harnesses play the game obediently, like a beginner who follows the coach, and print one `RESULT OK|FAIL | …` line per run. They aren't exported (`tests/*` is excluded).

**Lessons:**
```
PLAY=lesson:ID[:PLANE],... $G --headless --path . -s res://tests/qa/boot_lesson.gd
```
Options:
- `QA_DELAY=8`: a hesitant pilot.
- `QA_DOIT_UI=1`: only DO IT FOR ME.
- `QA_AIR=5`: a trace line every 5 s.
- `QA_MAXT`: maximum sim time.
- `KEEP_AP=1` (all harnesses): never turn the autopilot off, so it autolands.

**Missions:**
```
PLAY=mission:ID[:PLANE] | challenge:ID | daily:x   with -s res://tests/qa/boot_mission.gd
```
Options:
- `TRAFFIC=0..2`;
- `BAD=goaround:<agl>|nogear|long|nogo|notoclr`;
- `EVENT_GA=<ft>`, `EVENT_ENG=<ft>`;
- `SKY_DEBUG=1`.

**Free flight and abuse:**
```
FREE=PLANE:START:AIRPORT:TIME:WEATHER:TRAFFIC   with -s res://tests/qa/boot_free.gd
```
Options:
- `ABUSE=stall|high|fueloff|gearup|bank|dive|random`, with `ABUSE_DUR` and `ABUSE_DELAY`;
- `REAL=1`: real-time physics;
- `AIR_DBG=<t> AIR_EVERY=<frames>`: trace.

`ABUSE=gearup` is *expected* to end in a belly landing.

**Recommended regression set:**
- M1–M10;
- `lesson:` all 20, plus S4/S2/S6/E2 in `SC-T72`;
- `TRAFFIC=2` on M1/M7/M8;
- `ABUSE=high|fueloff|stall|bank`.

## Data and conventions
- **Mission IDs:** M1_first_revenue … M10_low_cloud.
- **Lesson IDs:** L1–L8, S1–S8, E1–E4. L8 is the shutdown lesson.
- **Planes:** SC-320 (default, free), SC-T72 turboprop, SC-190, SC-350 heavy.
- **Free version:** L1–L4, M1, the SC-320, day and clear weather, plus the daily challenge. Everything else comes with **Full Pilot**, a one-time Play Billing purchase (`full_pilot`).
- **`data/coach.json`:**
  - rules are checked in order (recover / step / wait / hint);
  - expressions use `s` = systems, `f` = flight model, `w` = flight scene, `ap` = autopilot;
  - save it with `json.dumps(indent=1, ensure_ascii=False) + "\n"`.
- **`data/lessons.json`:** save it with `indent=2`. Keep diffs small; don't re-format the whole file.
- **Per-plane numbers** (speeds, flap and gear limits, control names) come from `data/aircraft.json`. Never hard-code SC-320 speeds; see `_flap_spd()` and `deck_words()` in `flight.gd`.
- **`flight.gd`** is very large; grep for what you need. `coach_do()` holds every DO IT FOR ME action.

## Roadmap and open ideas
Open QA items (low impact):
- E1 lands 11–16 m off the centreline;
- the highlight arrow can cover text;
- long passive waits in some lessons;
- TCAS sense doesn't use the intruder's vertical speed.

Delivery:
- an automatic Google Play upload (internal track) from CI;
- the Play Console listing and the Full Pilot product set-up (see README "Free version and Full Pilot").

RotorCadet milestones (agreed plan; check in with the user after each):
- **M1 Look test:** done. Renderer and levels, Training Field, the Sparrow and its cockpit, Easy hover, the Core art pack in the cloud, Downloads.
- **M2 Flight school:** the full flight model, the HUD and coach, lessons H1–H9, missions T1–T2, the City pack (C1–C3), Full gating and the logbook.
- **M3 Rescue:** the Kestrel, hoist, sling, AFCS coupled approach, the Mountain pack, H12–H15.
- **M4 Fire and offshore:** bucket and fire (Wildfire pack), the Heron, the Offshore pack (waves, rig, ship: O1–O3, H16), H10–H11, weather, challenges and the daily challenge.
- **M5 Release:** Play AAB, packs promoted to stable, pre-launch report, QA round by subagents, tuning.

Add new plans here as they are agreed with the user.
