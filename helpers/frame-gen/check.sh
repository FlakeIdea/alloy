#!/bin/sh
# Builds Alloy's frame generation and FrameGenCheck, then checks, for x86_64 (Rosetta, as games run) and arm64:
#   - the generated middle of two synthetic frames (square halfway, HUD unchanged, closer to the truth than a repeat)
#   - pausing when it makes a game worse (made-up frame timings)
#   - the loader and the present hook in a program presenting 30 frames a second (made frames shown on our layer)
# Needs an Apple silicon Mac.   helpers/frame-gen/check.sh [output-folder]
set -e
cd "$(dirname "$0")"
OUT="${1:-$(mktemp -d)}"
mkdir -p "$OUT"
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fno-objc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -Wl,-U,_dlopen_from -o "$OUT/libAlloyFrameGen.dylib" AlloyFrameGen.m
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -framework Foundation -framework Metal -framework QuartzCore -framework CoreGraphics \
  -o "$OUT/libAlloyFrameGenCore.dylib" AlloyFrameGenCore.m
FAILED=0
for ARCH in x86_64 arm64; do
  clang -arch "$ARCH" -mmacosx-version-min=14.0 -fobjc-arc -O2 -framework Foundation -framework Metal \
    -framework QuartzCore -o "$OUT/FrameGenCheck-$ARCH" FrameGenCheck.m
  echo "== $ARCH: middle frame"
  "$OUT/FrameGenCheck-$ARCH" middle "$OUT/libAlloyFrameGenCore.dylib" || FAILED=1
  echo "(stress case, reported only)"; "$OUT/FrameGenCheck-$ARCH" middle "$OUT/libAlloyFrameGenCore.dylib" 160 || true
  echo "== $ARCH: lazy slot allocation and memory trimming"
  "$OUT/FrameGenCheck-$ARCH" memory "$OUT/libAlloyFrameGenCore.dylib" || FAILED=1
  echo "== $ARCH: pausing when frame generation makes a game worse"
  "$OUT/FrameGenCheck-$ARCH" governor "$OUT/libAlloyFrameGenCore.dylib" || FAILED=1
  echo "== $ARCH: present hook"
  LOG=$(DYLD_INSERT_LIBRARIES="$OUT/libAlloyFrameGen.dylib" ALLOY_FRAMEGEN=1 ALLOY_FRAMEGEN_FORCE=1 \
    ALLOY_FRAMEGEN_STATS_SECONDS=2 "$OUT/FrameGenCheck-$ARCH" present 2>&1) || FAILED=1
  echo "$LOG"
  echo "$LOG" | grep -q "Frame generation: on for a 640x360" || { echo "$ARCH: the hook never saw a frame"; FAILED=1; }
  echo "$LOG" | grep -Eq "made per second" || { echo "$ARCH: no frames were made"; FAILED=1; }
done
exit "$FAILED"
