#!/bin/bash
# Builds the engine test programs and runs one of them in a test environment, with a time limit.
#
#   Tests/engine/run.sh <engine folder> <program> [arguments...]
#
# <engine folder> holds wine/bin/wine (an Alloy engine, for example ~/Library/Application Support/Alloy/Runtimes/
# alloy-dxmt-0.80-cx26.3-9). <program> is d9bench32.exe, d9bench64.exe, callcost32.exe, callcost64.exe,
# bufstress32.exe, bufstress64.exe, waitrace32.exe, waitrace64.exe, waitcheck32.exe or waitcheck64.exe. Programs are
# built into $ENGINE_TEST_DIR (default /tmp/alloy-build/engine-tests), where the test environment lives too; the Wine
# environment folder path must stay short (Windows path limits). Mono and Gecko installers and Wine's crash dialog are
# turned off. Wine is shut down after $ENGINE_TEST_LIMIT seconds (default 120) if the program is still running. Wine's
# own messages go to $ENGINE_TEST_DIR/wine.log; the script prints how many "msync: warn: node memory pool exhausted"
# lines the wineserver wrote.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -ge 2 ] || { sed -n 's/^#   \(Tests\/engine\/run.sh .*\)/usage: \1/p' "$0"; exit 2; }
engine="$1" program="$2"; shift 2
wine="$engine/wine/bin/wine" wineserver="$engine/wine/bin/wineserver"
[ -x "$wine" ] || { echo "No Wine in $engine" >&2; exit 1; }
case "$program" in d9bench32.exe|d9bench64.exe|callcost32.exe|callcost64.exe|bufstress32.exe|bufstress64.exe|\
    waitrace32.exe|waitrace64.exe|waitcheck32.exe|waitcheck64.exe) ;;
    *) echo "Unknown program: $program" >&2; exit 2;; esac

dir="${ENGINE_TEST_DIR:-/tmp/alloy-build/engine-tests}" limit="${ENGINE_TEST_LIMIT:-120}"
mkdir -p "$dir"
export PATH="/opt/homebrew/bin:$PATH"
build() { # <source> <program> <bits>
    local out="$dir/$2" cc libs
    [ "$out" -nt "$here/$1" ] && return
    if [ "$3" = 32 ]; then cc="i686-w64-mingw32-gcc -msse2 -mfpmath=sse"; else cc="x86_64-w64-mingw32-gcc"; fi
    case "$1" in d9bench.c) libs="-ld3d9";; wait*.c) libs="";; *) libs="-lopengl32";; esac
    $cc -O2 "$here/$1" -o "$out" $libs -lgdi32 -luser32
}
build "${program%??.exe}.c" "$program" "${program: -6:2}"

export WINEPREFIX="$dir/pfx" WINEMSYNC=1 WINEDEBUG=-all ROSETTA_ADVERTISE_AVX=1 WINE_LARGE_ADDRESS_AWARE=1
export WINEDLLOVERRIDES="mscoree,mshtml="
"$wineserver" -k 2>/dev/null || true
if [ ! -f "$WINEPREFIX/system.reg" ]; then
    "$wine" wineboot -i >/dev/null 2>&1 || true
    "$wine" reg add 'HKCU\Software\Wine\WineDbg' /v ShowCrashDialog /t REG_DWORD /d 0 /f >/dev/null 2>&1 || true
    "$wineserver" -w
fi
cp "$dir/$program" "$WINEPREFIX/drive_c/$program"

"$wine" "C:\\$program" "$@" 2>"$dir/wine.log" | tr -d '\r' &
pid=$!
for ((i = 0; i < limit; i++)); do kill -0 $pid 2>/dev/null || break; sleep 1; done
kill -0 $pid 2>/dev/null && echo "(still running after ${limit} s: shutting this test environment's Wine down)"
"$wineserver" -k 2>/dev/null || true
wait $pid 2>/dev/null || true
echo "(wineserver: $(grep -c "node memory pool exhausted" "$dir/wine.log" || true) \"node memory pool exhausted\" warnings)"
