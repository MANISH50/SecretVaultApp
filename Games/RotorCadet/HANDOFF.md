# RotorCadet: handoff notes

Use this file to pick the work up again. For what each feature does in the game, see `README.md`.

## What it is
RotorCadet is a beginner-friendly Android helicopter sim:
- Godot 4.3 and GDScript, using the Mobile renderer.
- Unlike SkyCadet, it uses **real art**: CC0 photo-scanned textures, plus models made by our own Blender scripts. That art comes in **cloud packs** on GitHub Releases, not in the APK.

**Delivery:**
- Push to branch `ccr-bf2da875-ax0l4b`.
- The workflow `.github/workflows/rotorcadet-android.yml` runs these jobs: `sources` → `art` → `test` → `publish-packs` + `android`.
- The APK artifact is **RotorCadet-debug-apk**.

**Milestones:**
- M1 "Look test" is done.
- Next is M2 "Flight school": the full flight model, lessons H1–H9, the City pack and Full gating.
- The agreed plan for M2–M5 is in the root `CLAUDE.md` roadmap.

## Where things are
| Area | Files |
|---|---|
| Flight scene: glue, controls, tips, crash panel, benchmark run | `scripts/flight.gd` |
| Helicopter physics (rotor maths, ground effect, ETL, VRS, governor, skids, crashes) | `scripts/core/heli_model.gd`; numbers in `data/helicopters.json` |
| Easy hover / Normal / Pro help | `scripts/core/heli_assist.gd` |
| Settings, progress, helicopter and region data, scene changes | `scripts/core/game_state.gd` (autoload `GameState`) |
| Quality levels, benchmark, heat guard | `scripts/render/graphics.gd` (autoload `Graphics`) |
| Cloud packs: manifest, download queue, mount, remove | `scripts/core/packs.gd` (autoload `Packs`), `scripts/core/pack_job.gd` (one HTTP download) |
| Art the pack provides (optional; there is a built-in look without it) | `scripts/core/art_pack.gd` |
| World: terrain, water, trees and grass, sky, heliport | `scripts/world/world.gd`, `region_data.gd`, `heliport.gd`; `scripts/render/*.gd`; `shaders/` |
| Helicopter 3D model, rotor disc, cockpit gauges | `scripts/aircraft/heli_visual.gd`, `cockpit.gd`, `camera_rig.gd` |
| HUD, lever, stick pad, pedals, buttons | `scripts/ui/heli_hud.gd`, `collective.gd`, `cyclic_pad.gd`, `pedals.gd`, `touch_*.gd` |
| Menu, first-launch flow, Downloads, Settings, Credits | `scripts/main_menu.gd`, `scripts/ui/downloads.gd` |
| Region layout (pads, ponds, buildings, aprons, start spots) | `data/regions/training_field.json` |
| Pack download address | `data/packs_config.json` |

**Forked from SkyCadet v4.13.** Each file says so in its first line:
- `scripts/ui/touch_scroll.gd`
- `panel_skin.gd`
- `touch_button.gd`
- `tests/check_scripts.gd`

Fix bugs in both games where they apply.

## Art pipeline (all build tools in `tools/`, which Godot ignores)
1. **CC0 sources.**
   - `assets/sources.json` lists the candidate textures for each use.
   - `tools/fetch_assets.py` downloads them into `assets/cache`, checks each SHA-256 and writes `assets/sources.lock.json`.
   - This session can't reach Poly Haven or ambientCG, but CI can. The `sources` job mirrors everything to the `rotorcadet-sources` release as `sources-<hash of sources.json>.tar`.
   - To use the mirror here:
     ```
     curl -L -o /tmp/s.tar https://github.com/MANISH50/SecretVaultApp/releases/download/rotorcadet-sources/sources-<hash>.tar
     python3 tools/fetch_assets.py --mirror file:///tmp/s.tar
     ```
   - After changing `sources.json`, push. Once CI has mirrored it, pull the mirror and commit the new `sources.lock.json`.
2. **Terrain.** `python3 tools/bake_region.py` takes about 45 s and writes `data/regions/*.bin`.
   - These files are git-ignored. CI bakes them and passes them to the other jobs as the `rotorcadet-regions` artifact.
   - The APK includes them through `include_filter`.
3. **Core art.** Run `GODOT=$G tools/build_art.sh sd|hd`. It does, in order:
   - `make_textures.py` (layer arrays, concrete, bark; 1K for sd, 2K for hd);
   - Blender `tools/blender/sparrow.py` (the model, cockpit and AO bake);
   - `import_art.sh` (a two-pass import);
   - `build_packs.gd` → `export/packs/core-<v>-v<N>.pck` plus a JSON file.
4. **Checks.**
   - `tools/pck_list.py` lists a pack and fails on any code.
   - `tools/pack_check.sh <pck>` mounts the pack in a clean copy of the project and loads every file.
5. **Publishing (CI).**
   - `tools/publish_packs.sh` uploads new packs to `rotorcadet-packs-dev`, writes `manifest.json` (`tools/make_manifest.py`), keeps the previous version and verifies the public download.
   - **Published files never change.** To ship changed art, raise `"version"` in `dlc/<id>/pack.json`.
6. **Render check (CI).** `tools/ci_shots.sh` renders with xvfb and lavapipe.
   - The JPEGs go to the `rotorcadet-ci-shots` release as `pad_L2.jpg` and so on.
   - Download them from there to review the look from a cloud session; artifacts can't be downloaded here.

## Local setup (cloud container)
```
G=~/godot/Godot_v4.3-stable_linux.x86_64        # same install as SkyCadet (see root CLAUDE.md)
cd Games/RotorCadet
python3 tools/bake_region.py                    # once, or after changing the region layout
$G --headless --import --path .                 # also after adding a class_name
```
- **Compile check:** `$G --headless --path . res://tests/check_scripts.tscn`
- **Unit tests:** about 10 min.
  ```
  $G --headless --path . res://tests/run_tests.tscn > log 2>&1
  ```
  - `ONLY=test_pack_job,test_hover_trim` runs only some tests.
  - Always write to a file.
- **Play-through harness:** prints one `RESULT OK|FAIL | ...` line per run.
  ```
  FREE=<spot>[:<assist>[:<weather>]] $G --headless --path . -s res://tests/qa/boot_free.gd
  ```
  - spot: `pad_main`, `hover` or `cruise`.
  - The beginner climbs to 100 m, flies south, turns, flies back to the pad and lands within 8 m of its centre.
  - `ABUSE=vrs`: the lever stays fully down; Easy hover must avoid vortex ring.
  - `ABUSE=rollover`: full stick on the pad. Easy hover lifts off level; with `:2` (Pro) it must crash.
  - `QA_AIR=5` prints a trace line every 5 s; `QA_MAXT=<s>` sets the maximum sim time.
- **Screenshots** (real rendering):
  ```
  SHOTS=pad,hover,cruise,cockpit,orbit:140:-4:10,menu NOHUD=1 OUT=/tmp/shots FRAMES=40 \
    VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1920x1080x24" \
    $G --path . --windowed --resolution 1920x1080 --fixed-fps 60 -s res://tests/screenshots.gd
  ```
- **Blender:** `apt install blender python3-numpy`.

## Gotchas
- **Ubuntu's Blender has no OpenImageDenoise.** With `cycles.use_denoising` on, every bake comes out black. `sparrow.py` turns denoising off.
- **One-pass headless import.** It can read a glTF before its texture, and Godot then extracts a duplicate (`sparrow_sparrow_ao.png`). `import_art.sh` therefore imports twice, hiding the models in the first pass.
- **Pack UIDs.**
  - Generated files get deterministic uids (`tools/godot_uid.py`), so `.import` files stay stable.
  - Each pack carries `pack_index.json`, and `Packs.mount_file()` registers those uids so models find their textures.
- **Packs can't unmount.** Removing or updating a mounted pack is queued and applied at the next start (`Packs._apply_pending`).
- **A new `class_name`** needs `--import` before tests can see it. Otherwise the test run hangs on a parse error.
- **The SceneTree harness scripts** (`tests/qa/boot_*.gd`) can't name autoloads. They start a Node script (`free_play.gd`) that can.
- **Model flight time.** `HeliModel.t` is the model's own clock: hard landings only count after 1 s.
- **The Mobile renderer** has no SSAO, SSR, volumetric fog, TAA or FSR. The sky shader computes clouds in its full-resolution pass only.
- **Packs hold no code.** `build_packs.gd` refuses script files, `pck_list.py` fails on code, and `HeliVisual._no_scripts` refuses a model with a script.
