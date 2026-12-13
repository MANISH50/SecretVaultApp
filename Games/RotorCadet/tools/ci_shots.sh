#!/usr/bin/env bash
# CI render check: real Vulkan rendering on the CPU (xvfb + Mesa lavapipe). Takes the look
# screenshots at High and Lite, saves them as JPEG in $1 and, with UPLOAD=1, puts them on
# the rotorcadet-ci-shots pre-release (so they can be reviewed without the artifact store).
#   GODOT=... tools/ci_shots.sh /tmp/shots
set -euo pipefail
cd "$(dirname "$0")/.."
G="${GODOT:?set GODOT}"
OUT="${1:-/tmp/shots}"
mkdir -p "$OUT"
ICD=$(ls /usr/share/vulkan/icd.d/lvp_icd*.json 2>/dev/null | head -1)
run() {  # level, shots
  LEVEL="$1" SHOTS="$2" NOHUD="${3:-0}" OUT="$OUT" FRAMES=40 VK_ICD_FILENAMES="$ICD" timeout 1500 \
    xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path . --windowed --resolution 1920x1080 \
    --fixed-fps 60 -s res://tests/screenshots.gd 2>&1 | grep -E '^SHOT|SCRIPT ERROR' || true
}
run 2 "pad,hover,cruise,cockpit,orbit:140:-4:10" 1
run 2 "hover,menu"
run 0 "hover,cruise" 1
python3 - "$OUT" <<'PY'
import sys, glob, os
from PIL import Image
d = sys.argv[1]
for p in glob.glob(os.path.join(d, "*.png")):
    Image.open(p).convert("RGB").save(p[:-4] + ".jpg", quality=85)
    os.remove(p)
PY
n=$(ls "$OUT"/*.jpg 2>/dev/null | wc -l)
echo "render check: $n screenshots"
[ "$n" -ge 7 ] || { echo "::error::Render check made only $n screenshots"; exit 1; }
if [ "${UPLOAD:-0}" = "1" ]; then
  R="${GITHUB_REPOSITORY:?}"
  gh release view rotorcadet-ci-shots -R "$R" > /dev/null 2>&1 || gh release create rotorcadet-ci-shots -R "$R" --prerelease \
    --title "RotorCadet render check (latest CI screenshots)" --notes "Screenshots from the latest CI run of Games/RotorCadet, rendered on the CPU. Replaced on every run."
  gh release upload rotorcadet-ci-shots -R "$R" "$OUT"/*.jpg --clobber
fi
