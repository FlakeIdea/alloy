#!/bin/sh
# How frame generation paces a stand-in game (GameStandIn: a window that opens for a few seconds and closes itself).
#   helpers/frame-gen/pace.sh <out-folder> [<fps> <gpu-ms> <size>]...
# With no cases given: a 60 fps game on a full Retina picture with light, medium and heavy GPU work, and 30/40/45 fps.
# Prints, per case, the game's frame rate, made and shown pictures a second, and why made frames were lost.
# At 60 fps on 120 Hz a frame has 16.7 ms: the game's GPU work plus ours (3.3-4 ms at 3024x1964) must fit in it, or
# made frames come late; generation then holds the game at 40 fps and makes two frames per game frame (25 ms a frame),
# or pauses when even that does not fit. ALLOY_FRAMEGEN_TRIPLE and ALLOY_FRAMEGEN_LOW_DELAY pass through.
# Refuses to run while a game runs under Wine.
set -e
cd "$(dirname "$0")"
OUT="$1"; [ -n "$OUT" ] || { echo "usage: pace.sh <out-folder> [<fps> <gpu-ms> <size>]..."; exit 2; }
shift
if ps -axo comm | grep -Ei "\.exe$" | grep -Eviq "system32|steam"; then echo "a game is running: not measuring"; exit 1; fi
mkdir -p "$OUT"
clang -arch arm64 -mmacosx-version-min=14.0 -fno-objc-arc -Wall -Wextra -Werror -O2 -dynamiclib -Wl,-U,_dlopen_from \
  -o "$OUT/libAlloyFrameGen.dylib" AlloyFrameGen.m
clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -Wall -Wextra -Werror -O2 -dynamiclib -framework Foundation \
  -framework Metal -framework QuartzCore -framework CoreGraphics -o "$OUT/libAlloyFrameGenCore.dylib" AlloyFrameGenCore.m
clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -O2 -framework AppKit -framework Metal -framework QuartzCore \
  -o "$OUT/GameStandIn" GameStandIn.m
[ $# -gt 0 ] || set -- 60 5 3024x1964 60 12 3024x1964 60 15 3024x1964 30 20 3024x1964 40 15 3024x1964 45 12 3024x1964
while [ $# -ge 3 ]; do
  echo "== $1 fps game, $2 ms of GPU work a frame, $3"
  DYLD_INSERT_LIBRARIES="$OUT/libAlloyFrameGen.dylib" ALLOY_FRAMEGEN=1 ALLOY_FRAMEGEN_DEBUG=1 ALLOY_FRAMEGEN_STATS_SECONDS=5 \
    "$OUT/GameStandIn" "$1" "$2" 16 "$3" 2>&1 | grep -E "game [0-9.]+ fps|paused|no room|made frames lost|refresh apart" | sed 's/\[Alloy\] Frame generation: //' || true
  shift 3
done
