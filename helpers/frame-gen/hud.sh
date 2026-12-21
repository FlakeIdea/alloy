#!/bin/zsh
# How frame generation hands Apple's Metal HUD between the game's layer and its own. Builds the library from this
# folder and HUDCheck (a window like a game's, at 120 fps or at 30, where frame generation puts its layer up, pressing
# the HUD's toggle as Alloy's shortcut ⌥⌘M does), captures the window at each step and checks whether the HUD shows
# (its corner of the plain green picture is covered). A window opens at the bottom left for about a minute without
# taking focus; the terminal needs screen capture. Toggles come in pairs, so other programs' HUDs end as they began.
#   hud.sh [<out-folder>]
set -u
cd "$(dirname "$0")"
OUT="${1:-$(mktemp -d)}"
mkdir -p "$OUT"
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fno-objc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -Wl,-U,_dlopen_from -o "$OUT/libAlloyFrameGen.dylib" AlloyFrameGen.m || exit 1
clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -Wall -Wextra -Werror -O2 -dynamiclib \
  -framework Foundation -framework Metal -framework QuartzCore -framework CoreGraphics \
  -o "$OUT/libAlloyFrameGenCore.dylib" AlloyFrameGenCore.m || exit 1
clang -fobjc-arc -O1 -framework AppKit -framework Metal -framework QuartzCore -o "$OUT/HUDCheck" HUDCheck.m || exit 1
FAILED=0
# check <schedule> <expected, one digit a step: 1 the HUD shows, 0 it doesn't>
check() {
  local wid="" seen="" line name share
  local -a envs=(DYLD_INSERT_LIBRARIES="$OUT/libAlloyFrameGen.dylib" ALLOY_FRAMEGEN=1)
  [ "$1" != nohud ] && envs+=(MTL_HUD_ENABLED=1 MTL_HUD_HIDDEN=1 MTL_HUD_EXTRA_ELEMENTS=layerscale)
  echo "== $1"
  while IFS= read -r line; do
    case "$line" in
      WINDOW*) wid="${line#WINDOW }";;
      SHOT*)
        name="${${line#SHOT }%% *}"
        screencapture -x -o -l "$wid" -t bmp "$OUT/$1-$name.bmp"
        share=$(python3 -I - "$OUT/$1-$name.bmp" <<'PY'
import struct, sys
b = open(sys.argv[1], "rb").read()
off, = struct.unpack_from("<I", b, 10); w, h = struct.unpack_from("<ii", b, 18); step = struct.unpack_from("<H", b, 28)[0] // 8
row = (w * step + 3) & ~3; down = h < 0; h = abs(h); odd = total = 0
for y in range(0, int(h * 0.55), 2):
    base = off + (y if down else h - 1 - y) * row
    for x in range(int(w * 0.55), w, 2):
        B, G, R = b[base + x * step], b[base + x * step + 1], b[base + x * step + 2]
        total += 1; odd += not (G > 180 and R < 90 and B < 90)
print(round(100.0 * odd / max(total, 1), 1))
PY
)
        [ "${share%.*}" -ge 5 ] && seen+=1 || seen+=0
        echo "  $line HUD corner ${share}%";;
    esac
  done < <(env "${envs[@]}" "$OUT/HUDCheck" "$1" 2>/dev/null)
  if [ "$seen" = "$2" ]; then echo "  PASS ($seen)"; else echo "  FAIL: HUD seen $seen, expected $2"; FAILED=1; fi
}
# hud: shown by the toggle (B), on our layer (C), back on the game's when ours goes (D), then the toggle still hides and
# shows it (E, F); hidden while ours comes and goes (G, H), shown by the toggle after (I).
check hud 011101001
# hidden: loaded hidden, our layer comes and goes (B, C), the toggle then shows it (D).
check hidden 0001
# nohud: a game without the HUD: none appears when our layer comes and goes.
check nohud 000
[ $FAILED = 0 ] && echo PASS || echo FAIL
exit $FAILED
