#!/bin/zsh
# Runs every pass/fail program in Tests/engine against an installed engine, one after another, the way a game gets it
# (alloyctl run ... --graphics dxmt), and prints one line per test. Use it after any engine install to see that earlier
# fixes still hold. No game, no network, no microphone: micwait (it would ask for the microphone) and steamrestart (it
# needs a fake Steam set up) are left out.
#
#   scripts/test-engine/engine-tests.sh <alloyctl> <data-dir> <environment-id> <prefix-dir> <wineserver> <work-dir> [clip.mp4]
#
# <data-dir> is the app's data folder (ALLOY_DATA_DIR), <environment-id> an environment in it and <prefix-dir> that
# environment's folder; <wineserver> is the runtime's, used to stop each test's programs. Nothing else may be running in
# that environment. <work-dir> gets the built programs and each test's output. The media tests need [clip.mp4] (H.264 +
# AAC); without it they are skipped. Needs mingw-w64.
set -uo pipefail
[ $# -ge 6 ] || { sed -n '7,7p' "$0"; exit 2; }
ctl="${1:A}" data="${2:A}" env_id="$3" prefix="${4:A}" ws="${5:A}" work="${6:A}" clip="${7:-}"
src="${0:A:h:h:h}/Tests/engine"
[ -x "$ctl" ] && [ -x "$ws" ] && [ -d "$prefix/drive_c" ] || { echo "Check the alloyctl, wineserver and prefix paths" >&2; exit 1; }
sock="/tmp/.wine-$(id -u)/$(printf 'server-%x-%x' $(stat -f '%d %i' "$prefix"))/socket"
if [ -S "$sock" ]; then echo "A wineserver is running for $prefix; stop what runs there first" >&2; exit 1; fi
mkdir -p "$work/tmp"; export TMPDIR="$work/tmp"   # the compilers' temporary files stay in <work-dir>

build() { # build <name> <compiler> <source> <flags...>
  local name=$1 cc=$2 file=$3; shift 3
  "$cc" -O1 -static "$src/$file" -o "$work/$name.exe" "$@" 2>"$work/$name.build.txt" || { echo "build failed: $name" >&2; return 1; }
}
G64=x86_64-w64-mingw32-gcc X64=x86_64-w64-mingw32-g++ X32=i686-w64-mingw32-g++
build texinit $X64 texinit.cpp -ld3d11
build texinit32 $X32 texinit.cpp -msse2 -ld3d11
build psinputs $X64 psinputs.cpp -ld3d11
build psinputs32 $X32 psinputs.cpp -msse2 -ld3d11
build refusedpso $X64 refusedpso.cpp -ld3d11
build refusedpso32 $X32 refusedpso.cpp -msse2 -ld3d11
build metalcache $X64 metalcache.cpp
build metalcache32 $X32 metalcache.cpp -msse2
build upscalecap $X64 upscalecap.cpp -ld3d11
build upscalecap32 $X32 upscalecap.cpp -msse2 -ld3d11
build sotargets $X64 sotargets.cpp -ld3d11
build sotargets32 $X32 sotargets.cpp -msse2 -ld3d11
build outtypes $X64 outtypes.cpp -ld3d11
build outtypes32 $X32 outtypes.cpp -msse2 -ld3d11
build inlayout $X64 inlayout.cpp -ld3d11
build inlayout32 $X32 inlayout.cpp -msse2 -ld3d11
build border $X64 border.cpp -ld3d11
build border32 $X32 border.cpp -msse2 -ld3d11
build border12 $X64 border12.cpp -ldxguid
build bccopy12 $X64 bccopy12.cpp -ldxguid
build depthcopy12 $X64 depthcopy12.cpp -ldxguid
build psinputs12 $X64 psinputs12.cpp -ldxguid
build slold $X64 slold.cpp
build fontfolder $X64 fontfolder.cpp -municode -lgdi32 -ldwrite
build displaydepth $G64 displaydepth.c -ldxgi -luuid
build fxcompile $X64 fxcompile.cpp -ld3d11 -ldxguid
build heapaddr $X64 heapaddr.cpp
build meshsig $X64 meshsig.cpp
build bindtier $X64 bindtier.cpp -ldxguid
build atomics64 $X64 atomics64.cpp
build mesh12 $X64 mesh12.cpp
build so12 $X64 so12.cpp
build d2dstart $X64 d2dstart.cpp -ld2d1
build dirwatch $G64 dirwatch.c
build asianfonts $G64 asianfonts.c -lgdi32
build gpuluid $X64 gpuluid.cpp -ld3d12 -ldxgi -lsetupapi -lgdi32 -ldxguid
build gpuluid32 $X32 gpuluid.cpp -msse2 -ldxgi -lsetupapi -lgdi32 -ldxguid
build allocinfo $X64 allocinfo.cpp -ld3d12 -ldxguid
build consoletitle $G64 consoletitle.c
build waitcheck $G64 waitcheck.c
build waitrace $G64 waitrace.c
build staleiosb $G64 staleiosb.c -lntdll
build staleiosb32 i686-w64-mingw32-gcc staleiosb.c -lntdll
build stackend $G64 stackend.c -O0
build stackend32 i686-w64-mingw32-gcc stackend.c -O0
build xaprio $X64 xaprio.cpp -static -lxaudio2_9 -lole32
build xaprio32 $X32 xaprio.cpp -static -lxaudio2_9 -lole32
build avrtprio $G64 avrtprio.c
build avrtprio32 i686-w64-mingw32-gcc avrtprio.c
build vcver $X64 vcver.cpp -lversion
build mfread $G64 mfread.c -municode -lmfreadwrite -lmfplat -lmfuuid -lole32
if [ -n "$clip" ]; then
  build mfsession $X64 mfsession.cpp -municode -lmf -lmfplat -lmfuuid -lole32 -luuid
fi

typeset -a lines
run() { # run <name> <pass pattern> [args...]: passes when the output has the pattern and no "RESULT: FAIL"
       # (nor the text in $forbid, when set: forbid=<text> run ...); ctlargs=<options> run ... adds alloyctl options
  local name=$1 want=$2; shift 2
  [ -f "$work/$name.exe" ] || { lines+=("$(printf '%-14s %s' $name 'not built')"); return; }
  local out="$work/$name.out"
  ALLOY_DATA_DIR="$data" timeout 170 "$ctl" run "$env_id" "$work/$name.exe" --graphics dxmt --timeout 90 ${=ctlargs:-} \
    -- "$@" >"$out" 2>&1
  WINEPREFIX="$prefix" "$ws" -k >/dev/null 2>&1; sleep 2
  local res; res=$(grep -a -m1 -o "RESULT: .*" "$out" | tr -d '\r')
  if grep -a -q -- "$want" "$out" && ! grep -a -q "RESULT: FAIL" "$out" &&
     { [ -z "${forbid:-}" ] || ! grep -a -q -- "$forbid" "$out"; }; then
    lines+=("$(printf '%-14s ok    %s' $name "${res:-$want}")")
  else
    lines+=("$(printf '%-14s FAIL  %s' $name "${res:-no result, see $name.out}")")
  fi
}
run texinit "RESULT: PASS"
run texinit32 "RESULT: PASS"
run psinputs "RESULT: PASS"
run psinputs32 "RESULT: PASS"
run refusedpso "RESULT: PASS"
run refusedpso32 "RESULT: PASS"
# Stream output after a geometry shader draw in the same pass (DXMT 0025).
forbid="unimplemented stream output" run sotargets "RESULT: PASS"
forbid="unimplemented stream output" run sotargets32 "RESULT: PASS"
# A window opened before Direct3D loads: Metal still takes the engine's shader cache folder (Wine patch 0036).
forbid="Failed to set Metal cache path" run metalcache "RESULT: device made" window
forbid="Failed to set Metal cache path" run metalcache32 "RESULT: device made" window
# Upscaling at 3x: a picture that would be larger than the display is upscaled less (DXMT 0024). Assumes a display
# smaller than 4800x3000 and at least 1920x1200, as this Mac's.
ctlargs="--metalfx 3" forbid="for a 640x400 picture" run upscalecap "for a 1600x1000 picture (3x capped"
ctlargs="--metalfx 3" forbid="for a 640x400 picture" run upscalecap32 "for a 1600x1000 picture (3x capped"
run outtypes "RESULT: PASS"
run outtypes32 "RESULT: PASS"
run inlayout "RESULT: PASS"
run inlayout32 "RESULT: PASS"
run border "RESULT: PASS"
run border32 "RESULT: PASS"
run border12 "RESULT: PASS"
run bccopy12 "RESULT: PASS"
run depthcopy12 "RESULT: PASS"
# Pixel inputs the vertex shader doesn't write, or writes with another type (Devil May Cry 5): read as 0 / as written.
run psinputs12 "RESULT: PASS"
# Streamline 1.x settings are refused, not read at the wrong places (Returnal, GitHub issue 6).
run slold "RESULT: PASS"
run fontfolder "RESULT: PASS"
run displaydepth "RESULT: PASS"
run fxcompile "RESULT: PASS"
run heapaddr "RESULT: PASS"
run meshsig "RESULT: PASS"
run bindtier "RESULT: PASS"
# Shader Model 6.6 64-bit atomics on typed textures (D3D12 tree; needs its d3d12.dll and winemetal.so together, and a
# GPU that has them: Apple8, M2, or later).
run atomics64 "RESULT: PASS"
# DirectX 12 mesh and amplification shaders as Metal mesh and object functions (D3D12 tree; needs its d3d12.dll and
# winemetal.so together, and a Metal 3 GPU).
run mesh12 "RESULT: PASS"
# Direct3D 12 stream output from a vertex shader (D3D12 tree; needs its d3d12.dll and winemetal.so together).
run so12 "RESULT: PASS"
run d2dstart "RESULT: PASS"
# Folder watches (the engine's wineserver is built with libinotify): a store sees its own downloads finish.
run dirwatch "RESULT: PASS"
# Windows' East Asian font names get Mac fonts with the right glyphs.
run asianfonts "RESULT: PASS"
# The graphics card has one id everywhere a game reads it (DXGI, Direct3D 12, the device list): Diablo IV.
run gpuluid "RESULT: PASS"
run gpuluid32 "RESULT: PASS"
# A texture is never said to need 0 bytes (Unreal Engine divides by the answer).
run allocinfo "RESULT: PASS"
# A console program without a terminal can set its title and code pages (Wine patch 0043).
run consoletitle "RESULT: PASS"
run waitcheck "PASS"
# A finished overlapped read whose status block was freed (Wine patch 0038): the main thread must live on.
forbid="nested exception on signal stack" run staleiosb "RESULT: survived"
forbid="nested exception on signal stack" run staleiosb32 "RESULT: survived"
# A thread out of stack ends the process (Wine patch 0039); before, the process stayed alive and printed RESULT: FAIL.
run stackend "started"
run stackend32 "started"
# XAudio2's mixing thread runs time critical (Wine patch 0040). "RESULT: SKIP" when the Mac has no sound output.
run xaprio "RESULT: \(PASS\|SKIP\)"
run xaprio32 "RESULT: \(PASS\|SKIP\)"
# A thread registered as "Pro Audio" runs time critical and gets its priority back (Wine patch 0042).
run avrtprio "RESULT: PASS"
run avrtprio32 "RESULT: PASS"
run waitrace "" 10 4
if grep -a -q "pool exhausted" "$work/waitrace.out" 2>/dev/null; then lines[-1]="$(printf '%-14s FAIL  %s' waitrace 'msync pool exhausted')"; fi
if [ -n "$clip" ]; then
  wclip="Z:${clip:A:gs#/#\\#}"
  run mfread "RESULT: plays" "$wclip"
  run mfsession "RESULT: plays" "$wclip" twice
fi
# Windows Media and MPEG-1 videos (scripts/build-gstreamer.sh's ASF and MPEG readers and FFmpeg decoders). The clips are
# made here with the Mac's own ffmpeg when there is one: two seconds of a test pattern with a tone.
if command -v ffmpeg >/dev/null 2>&1; then
  mkdir -p "$work/clips"
  [ -f "$work/clips/test.wmv" ] || ffmpeg -v error -y -f lavfi -i testsrc=size=320x240:rate=30 -f lavfi -i sine=frequency=440 \
    -t 2 -c:v wmv2 -c:a wmav2 "$work/clips/test.wmv"
  [ -f "$work/clips/test.mpg" ] || ffmpeg -v error -y -f lavfi -i testsrc=size=320x240:rate=30 -f lavfi -i sine=frequency=440 \
    -t 2 -c:v mpeg1video -c:a mp2 -f mpeg "$work/clips/test.mpg"
  for kind in wmv mpg; do
    [ -f "$work/clips/test.$kind" ] && [ -f "$work/mfread.exe" ] || continue
    cp "$work/mfread.exe" "$work/mfread-$kind.exe"
    kclip="$work/clips/test.$kind"
    run mfread-$kind "RESULT: plays" "Z:${kclip:gs#/#\\#}"
  done
fi
rm -f "$prefix/drive_c/vcver.log"
run vcver ""
lines[-1]="$(printf '%-14s info  %s' vcver "$(grep -a -m1 -o 'RESULT: .*' "$prefix/drive_c/vcver.log" 2>/dev/null | tr -d '\r') (depends on the environment)")"
print -l -- $lines
! print -l -- $lines | grep -q " FAIL \| not built"
