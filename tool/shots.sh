#!/usr/bin/env bash
# Render the app's screens to PNG with a synthetic ski day (no phone needed).
#   tool/shots.sh [out-dir] [test-file...]
# out-dir defaults to build/shots. TILE_DIR may point at pre-fetched map tiles
# (<layer>/<z>/<x>/<y>.png); without it maps are drawn on a plain background.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/shots}"
shift || true
mkdir -p "$out"
export SHOT_DIR="$(cd "$out" && pwd)"
if [ "$#" -eq 0 ]; then set -- test/shots; fi
flutter test "$@"
echo "PNGs in $SHOT_DIR"
