#!/usr/bin/env bash
# Render the real Flutter screens at store screenshot sizes.
# Usage: tool/store_shots.sh [out-root]
set -euo pipefail
cd "$(dirname "$0")/.."
root="${1:-build/store-shots}"
# logical size close to the designed 412x892 phone; pixel size is exact for each store.
# Play phone: 1080x2340 (~19.5:9). iPhone 6.9": 1320x2868. iPhone 6.5": 1284x2778.
render() {
  local name="$1" width_px="$2" height_px="$3" width_dp="$4"
  local dpr
  dpr="$(python3 -c "print($width_px / $width_dp)")"
  local height_dp
  height_dp="$(python3 -c "print($height_px / ($width_px / $width_dp))")"
  local out="$root/$name"
  mkdir -p "$out"
  echo "Rendering $name at ${width_px}x${height_px} (dp ${width_dp}x${height_dp}, dpr $dpr)"
  SHOT_DIR="$(cd "$out" && pwd)" SHOT_WIDTH_DP="$width_dp" SHOT_HEIGHT_DP="$height_dp" SHOT_DPR="$dpr" \
    flutter test --reporter compact \
      test/shots/track_shots_test.dart \
      test/shots/map_shots_test.dart \
      test/shots/friends_shots_test.dart \
      test/shots/friends_map_shots_test.dart \
      test/shots/day_history_shots_test.dart \
      test/shots/directions_shots_test.dart \
      test/shots/settings_shots_test.dart     || echo "Some $name tests failed; keeping the PNGs that were written."
}


render play-phone 1080 2340 412
render iphone-6.9 1320 2868 440
render iphone-6.5 1284 2778 428
echo "Done. PNGs under $root"
