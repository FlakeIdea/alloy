#!/bin/zsh
# Checks the engine's sound decoders with small programs of our own, without any game:
#  - raw AAC handed to the AAC decoder without its 2-byte config (patches/wine/0021), and with it;
#  - WMA 2 handed to the WMA decoder (FFmpeg through gst-libav), described the way Wine's XAudio2 does for xWMA,
#    and compared with what Windows' own decoder produced for the same data;
#  - the same WMA 2 data played through XAudio2 with the volume at zero.
#
#   scripts/test-engine/sound-tests.sh <runtime-dir> <wine-prefix> <wine-source-dir> <work-dir>
#
# <wine-source-dir> is sources/wine from CrossOver's source release: its tests hold a Microsoft-encoded WMA sample
# (wmaencdata.bin) and Windows' decode of it (wmadecdata.bin). Needs mingw-w64, afconvert and python3. The prefix
# must have been made with this runtime, and nothing else may be running in it.
set -euo pipefail
[ $# -eq 4 ] || { sed -n '8,8p' "$0"; exit 2; }
rt="${1:A}" prefix="${2:A}" wine_src="${3:A}" work="${4:A}" here="${0:A:h}/sound"
[ -x "$rt/wine/bin/wine" ] || { echo "No wine in $rt" >&2; exit 1; }
if pgrep -f "wineserver" >/dev/null; then echo "A wineserver is running; stop the game it belongs to first" >&2; exit 1; fi
mkdir -p "$work" "$prefix/drive_c/sndtest"
x86_64-w64-mingw32-gcc -O1 -o "$work/sndtest.exe" "$here/sndtest.c" -lmfplat -lole32 -luuid
x86_64-w64-mingw32-gcc -O1 -o "$work/xa2test.exe" "$here/xa2test.c" -lxaudio2_8 -lole32
python3 -I - "$work" <<'PY'
import sys, wave, struct, math
for rate in (48000, 44100):   # 3 s, 440 Hz left and 660 Hz right
    w = wave.open(f"{sys.argv[1]}/tone{rate}.wav", "wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
    w.writeframes(b"".join(struct.pack("<hh", int(12000 * math.sin(2 * math.pi * 440 * i / rate)),
                                       int(12000 * math.sin(2 * math.pi * 660 * i / rate))) for i in range(rate * 3)))
    w.close()
PY
for r in 48000 44100; do afconvert -f adts -d aac -b 128000 "$work/tone$r.wav" "$work/tone$r.aac"; done
cp "$work"/sndtest.exe "$work"/xa2test.exe "$work"/tone*.aac "$wine_src"/dlls/mf/tests/wma{enc,dec}data.bin "$prefix/drive_c/sndtest/"

export WINEPREFIX="$prefix" WINEDEBUG=fixme-all GST_PLUGIN_SYSTEM_PATH_1_0="$rt/wine/lib/gstreamer-1.0" \
       GST_PLUGIN_PATH_1_0="" GST_REGISTRY_1_0="$work/gst-registry.bin" GST_REGISTRY_FORK=no
run() { perl -e 'alarm shift; exec @ARGV' 80 "$rt/wine/bin/wine" "$@" 2>&1 | grep -E "RESULT|ERROR|winediag|: 0x[1-9a-f]" || true; }
d="$prefix/drive_c/sndtest"; rm -f "$d"/out-*(N)
for r in 48000 44100; do
    run 'C:\sndtest\sndtest.exe' aac "C:\\sndtest\\tone$r.aac" "C:\\sndtest\\out-aac$r-noconfig.pcm" noconfig
    run 'C:\sndtest\sndtest.exe' aac "C:\\sndtest\\tone$r.aac" "C:\\sndtest\\out-aac$r-config.pcm" config
    python3 -I "$here/analyze.py" aac "$d/out-aac$r-noconfig.pcm" $r
    cmp -s "$d/out-aac$r-noconfig.pcm" "$d/out-aac$r-config.pcm" && echo "AAC $r Hz: without the config = with the config" ||
        echo "AAC $r Hz: DIFFERENT without the config"
done
run 'C:\sndtest\sndtest.exe' wma 'C:\sndtest\wmaencdata.bin' 'C:\sndtest\out-wma.f32' 1487 22050 2 4003 faudio
python3 -I "$here/analyze.py" wma "$d/out-wma.f32" "$d/wmadecdata.bin"
run 'C:\sndtest\xa2test.exe' 'C:\sndtest\wmaencdata.bin' 1487 22050 2 4003 "$(( $(stat -f %z "$d/out-wma.f32") / 2 ))"
"$rt/wine/bin/wineserver" -w
