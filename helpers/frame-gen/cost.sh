#!/bin/sh
# Development only: what a build of the frame generation costs on the GPU and how good its made frames are, to compare
# one version with another. Nothing here is used by Alloy.
#
#   helpers/frame-gen/cost.sh <out-folder> [frames-folder]
#
# Builds AlloyFrameGenCore.m (as it is in this folder) and FrameGenCheck into <out-folder>, then:
#   - the marker cases: between two frames and past the second (low delay), background moving 3 to 30 px
#   - GPU time per made frame at 1800x1169 and 3024x1964, with each step timed on its own
#   - if [frames-folder] has saved frames (big/tNN-1.raw, -2, -3 at 3024x1964 and small/ at 1800x1169, BGRA8: three
#     frames in a row), the middle of the first and third against the second (PSNR), and the GPU time on them
# Needs an Apple silicon Mac with nothing else busy on the GPU (times only ever get longer); it refuses to run while a
# game is running under Wine (its numbers would be wrong, and the game slower).
#
#   helpers/frame-gen/cost.sh --frames <recording> <frames-folder> [seconds ...]
#
# Makes such a frames-folder from a recording of a game (needs ffmpeg): three frames in a row from each of the given
# moments (every 10 seconds from 40 to 150 by default), at both sizes. A recording is not what the game drew (it is
# compressed, and its frames are not evenly spaced), so the PSNR only compares one build with another.
set -e
if [ "$1" = "--frames" ]; then
  VIDEO="$2"; FRAMES="$3"
  [ -f "$VIDEO" ] && [ -n "$FRAMES" ] || { echo "usage: cost.sh --frames <recording> <frames-folder> [seconds ...]"; exit 2; }
  shift 3
  [ $# -gt 0 ] || set -- 40 50 60 70 80 90 100 110 120 130 140 150
  mkdir -p "$FRAMES/big" "$FRAMES/small"
  N=0
  for T in "$@"; do
    N=$((N + 1)); NAME=$(printf "t%02d" "$N")
    ffmpeg -v error -y -ss "$T" -i "$VIDEO" -frames:v 3 -fps_mode passthrough -vf scale=3024:1964:flags=area -pix_fmt bgra \
      -f image2 -c:v rawvideo "$FRAMES/big/$NAME-%d.raw" 2>/dev/null
    ffmpeg -v error -y -ss "$T" -i "$VIDEO" -frames:v 3 -fps_mode passthrough -vf scale=1800:1169:flags=area -pix_fmt bgra \
      -f image2 -c:v rawvideo "$FRAMES/small/$NAME-%d.raw" 2>/dev/null
  done
  echo "$N sets of three frames in $FRAMES"
  exit 0
fi
cd "$(dirname "$0")"
OUT="$1"
FRAMES="$2"
[ -n "$OUT" ] || { echo "usage: cost.sh <out-folder> [frames-folder]"; exit 2; }
if ps -axo comm | grep -Eiqx ".*(wineserver|alloyctl|steam_osx)"; then echo "a game is running: not measuring"; exit 1; fi
mkdir -p "$OUT"
clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -framework Foundation -framework Metal -framework QuartzCore -framework CoreGraphics \
  -o "$OUT/libAlloyFrameGenCore.dylib" AlloyFrameGenCore.m
clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -O2 -framework Foundation -framework Metal \
  -framework QuartzCore -o "$OUT/FrameGenCheck" FrameGenCheck.m
CORE="$OUT/libAlloyFrameGenCore.dylib"
CHECK="$OUT/FrameGenCheck"
echo "== marker cases (640x360)"
for PHASE in 0.5 1.5 1.8; do
  for BG in 3 6 12 30; do
    FRAMEGEN_CHECK_PHASE=$PHASE FRAMEGEN_BG=$BG "$CHECK" middle "$CORE" 2>&1 | tr '\n' ' ' |
      sed -E 's/.*HUD pixels changed: ([0-9]+) of.*centre marker: ([0-9]+) of [0-9]+ pixels changed, ([0-9]+) marker.*generated ([0-9.]+) dB.*(PASS|FAIL).*/\1 \2 \3 \4 \5/' |
      { read -r HUD BAD GHOST DB RESULT || true; echo "phase $PHASE bg $BG: HUD changed $HUD, marker changed $BAD, copies $GHOST, $DB dB $RESULT"; }
  done
done
for SIZE in 1800x1169 3024x1964; do
  echo "== steps at $SIZE (synthetic scene, ms on the GPU, each the fastest of 12)"
  FRAMEGEN_PROFILE=1 FRAMEGEN_SIZE=$SIZE "$CHECK" middle "$CORE" 2>&1 | grep -E "^steps" || true
done
[ -d "$FRAMES" ] || exit 0
for SET in small:1800x1169 big:3024x1964; do
  DIR="$FRAMES/${SET%%:*}"; SIZE="${SET##*:}"
  [ -d "$DIR" ] || continue
  echo "== saved frames at $SIZE: PSNR made | repeat | blend || 1/8 size made | repeat | blend | ms"
  for A in "$DIR"/*-1.raw; do
    B="${A%-1.raw}"
    printf "%s " "$(basename "$B")"
    "$CHECK" files "$CORE" "$B-1.raw" "$B-2.raw" "$B-3.raw" "$SIZE" 80 2>&1 |
      sed -E 's/PSNR to the real middle frame: made //;s/ dB//;s/ \| (repeat|blend) / | /g;s/\|\| 1\/8 size: made /|| /;s/ ms GPU//'
  done | tee "$OUT/frames-$SIZE.txt"
  B="$(ls "$DIR"/*-1.raw | sed -n 2p)"; B="${B%-1.raw}"
  printf "%s " "$(basename "$B")"
  FRAMEGEN_PROFILE=1 "$CHECK" files "$CORE" "$B-1.raw" "$B-2.raw" "$B-3.raw" "$SIZE" 80 2>&1 | grep -E "^steps" || true
  awk '{ m += $2; s += $8; t += $NF; n++ } END { if (n) printf "mean: made %.2f dB, 1/8 size %.2f dB, %.2f ms\n", m / n, s / n, t / n }' "$OUT/frames-$SIZE.txt"
done
