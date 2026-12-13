# RotorCadet Heli Academy

A beginner-friendly helicopter flight sim for Android, built with Godot 4.3 (GDScript, Mobile renderer). It is the sister game of SkyCadet (`Games/SkyCadet`).

- **Learn to fly a helicopter** with realistic physics and beginner help.
- **Real art from the cloud.** Photo-scanned textures and detailed models come in downloadable packs, so the app stays small (about 25 MB).
- **Business model:** free, with a one-time Full unlock (`full_rotor`), which arrives in a later milestone.

The full plan (helicopters, lessons, regions, milestones M1–M5) is in the repo history and HANDOFF.md. This file lists what each version does.

## M1 "Look test" (v0.1)
Use this build to judge the look and the feel on your phone.

### Flying
- **The RC-1 Sparrow**, a 2-seat trainer helicopter. Its physics model includes:
  - real rotor maths: hover power, ground effect near the ground, translational lift from about 15 kt, and vortex ring state in steep, slow descents;
  - a governor that holds the rotor speed, with torque that needs pedal;
  - skids that sit on slopes, and dynamic rollover.
- **Touch controls:**
  - the LEVER (collective) on the left;
  - the STICK (cyclic) pad on the right;
  - the PEDALS slider at the bottom.
  - On a keyboard: arrows for the stick, W/S for the lever, A/D for the pedals.
- **Three help levels** (HELP button or Settings):
  - **Easy hover** (the default). The stick sets your speed: let go and the helicopter stops and holds the spot, even in gusts. The lever sets your climb rate: let go and it holds the height. The pedals are automatic. Protections stop overpitching, keep slow descents out of vortex ring state, limit the bank to 30° and cushion the touchdown. If you let go of the lever at touchdown, the helicopter settles onto its skids.
  - **Normal:** attitude and heading hold, with a raw lever.
  - **Pro:** rate damping only.
- **Crash reasons explained:** tail strike, rollover, hard landing, water, rotor strike.
- **Free flight** in the Training Field. You can start on the pad, in a hover or cruising, and choose the time of day and the weather.
- **Views:** chase, cockpit and orbit. You can drag to look around; double-tap to look ahead again.

### World and graphics
- **Training Field:** a 6 × 6 km island with a heliport, an apron, a hangar, a tower, a hover square, a pond, forested hills and a hilltop pad. The terrain is baked by `tools/bake_region.py`.
- **Graphics levels:**

  | | Lite | Medium | High | Ultra |
  |---|---|---|---|---|
  | Render scale | 0.7 | 0.8 | 0.9 | 1.0 |
  | Anti-aliasing | FXAA | FXAA | MSAA 2× | MSAA 4× |

  Shadows, trees, grass and water detail also rise with the level.
  - On first launch, a 20-second check picks the level. It is never more than one level above the guess from the phone's graphics chip.
  - If the phone can't keep up, the game drops one level.
- **Visuals:**
  - a custom sky with clouds and time of day;
  - terrain with photo-scanned layers;
  - instanced trees and grass that bend in the rotor downwash;
  - dust and spray under the rotor;
  - a pond and the sea.
  - Grass is kept off the pads, apron and buildings.

### Cloud art packs
- **Core art pack:**
  - photo-scanned ground (CC0, from Poly Haven and ambientCG);
  - the detailed Sparrow with its cockpit, live gauges and baked ambient occlusion (made by our own Blender script);
  - concrete and tree bark.
  - Sizes: Standard about 7 MB, HD about 26 MB. CI reports the real sizes.
- **Where the packs live:** on this repo's GitHub Releases. Debug builds read `rotorcadet-packs-dev`; Play builds will read `rotorcadet-packs`.
- **First launch:** the graphics check runs, then the game offers the Core art pack with its size. You can fly straight away with the simple built-in look.
- **Downloads screen:**
  - pack sizes, updates and the storage used;
  - a choice of Standard or HD;
  - remove a pack.
- **Reliable downloads:**
  - a dropped download resumes where it stopped (up to 3 retries);
  - every file is checked with SHA-256;
  - free space is checked first;
  - installed packs work offline.
  - Removing or updating a pack takes effect at the next start.
- **Safety:** packs hold only textures, models and data, never code. CI and the app both check this.

### Credits
Settings → Credits lists every third-party texture with its author and CC0 licence.
