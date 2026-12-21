#!/bin/bash
# Fills gaps in Alloy runtimes built from CrossOver's source release, without rebuilding all of Wine:
#  - kernelbase.dll with the patches in patches/wine (Steam's web helper draws its windows);
#  - GnuTLS for bcrypt and schannel (secur32), so Windows programs can verify certificates and use HTTPS.
#    gmp, nettle and GnuTLS come from the same release and are linked into one libgnutls.30.dylib;
#  - winegstreamer with GStreamer (scripts/build-gstreamer.sh), so games can play MP4/H.264 videos through Media
#    Foundation and DirectShow. Without it, Unreal Engine menus that use a video background stay blank. Its media
#    source waits for each stream's samples separately, so a video with large audio chunks cannot freeze the game.
#    Its H.264 decoder decodes to system memory when the game's Direct3D device has no NV12 textures (DXMT), so
#    Unreal Engine 5's Electra player gets frames;
#  - winemac.so, which keeps ProMotion displays at 120 Hz when a game asks for 60 Hz exclusive fullscreen, and keeps a
#    cursor the game hid from coming back over it, and scales a game's picture smoothly when it is stretched to the
#    screen by an uneven ratio (fullscreen at a resolution other than the display's),
#    and keeps the mouse's motion at a screen edge when a game reads its events slowly (looking around stopped there
#    at low frame rates);
#  - ntdll.so, which starts each Windows program from a small app bundle in the games category, so macOS turns on
#    Game Mode for it, and reports the Mac's real processor speed;
#  - wineserver, which saves the registry from a child process, and with ntdll.so takes a thread's msync wait back
#    out of the server's lists when the thread stops waiting early (a leak that filled the server's pool);
#  - winebus.so with SDL2 (zlib licence, its release tarball from GitHub, checksum pinned), so PlayStation, Switch Pro
#    and other controllers reach games as Xbox (XInput) controllers. Without SDL, games that read only XInput, such as
#    Dark Souls III, ignore them. With SDL loaded, Wine's IOHID bus leaves game controllers to it.
#    winebus.sys is built too: patch 0023 leaves DualShock 4 and DualSense controllers to SDL as well (Wine keeps
#    them as raw HID devices otherwise, which XInput games do not read).
#    SDL carries Alloy's patches in patches/sdl: with 0001 and Wine patch 0049, PlayStation and Nintendo controllers
#    are read with SDL's own drivers and every other one (wired Xbox controllers) through macOS's Game Controller
#    framework.
#  - win32u.so with patch 0026 (the pointer's speed in a game whose display mode is emulated).
#  - ncrypt.dll, which makes ECDSA keys and keeps named keys (the Epic Games Launcher signs its sign-in with one).
#  - combase.dll with patch 0031: a thread without COM that asks for a Windows Runtime class gets the multithreaded
#    apartment started, as on Windows (Marvel's Spider-Man 2 and Ghost of Tsushima ended at once without it).
#  - winecoreaudio.so with patch 0032: macOS's microphone question no longer freezes Steam or a game while it waits
#    for the player's answer.
#  - wined3d.dll (both architectures) with patch 0033: Wine's shader compiler, inside wined3d, builds effects with the
#    shaders their passes compile (CompileShader in fx_4_0/fx_5_0), as game UI libraries do at start.
#  - mf.dll and mfreadwrite.dll (both architectures) with patch 0034: a game that asks a media session for float audio
#    without a bit depth gets 32-bit float, not "float, 16 bits", so the audio converter starts and the movie ends
#    (before, the session never reported the end and a game waiting for its intro movie waited forever).
#  - winemac.so also carries patch 0035: a display macOS drives in 10-bit colour offers games 32-bit modes (Sekiro and
#    Dark Souls III crashed opening their graphics settings when the list had none).
#  - ntdll.so also carries patches 0038 (a finished I/O whose status block was freed no longer kills the thread:
#    Steam's updater) and 0039 (a thread out of stack ends the process instead of freezing it).
#  - xaudio2_*, xactengine*, xapofx* and x3daudio* (both architectures) with patch 0040: FAudio's mixing thread runs
#    at time-critical priority and its priority call works (sound stuttered when a game was busy).
#  - winecoreaudio.so also carries patch 0041 (it says in the log when the sound ran dry), and avrt.dll patch 0042
#    (threads that register a multimedia task get its priority).
#  - kernelbase also carries patch 0037 (the EA app and Amazon Games draw their windows).
#    and patch 0043 (a console-type game without a terminal can set its title: Absolum).
#  - and patch 0036: programs on Alloy's engine get its Metal shader cache folder (linked to the game's own) as the
#    driver starts; Metal keeps the folder it has once a window is open, and many games open one before Direct3D.
#
#   scripts/patch-wine-runtime.sh <crossover-sources-26.3.0.tar.gz> <runtime-dir>...
#
# <runtime-dir> is a folder under ~/Library/Application Support/Alloy/Runtimes (it holds alloy-runtime.json).
# The first original of each replaced file is kept in <runtime-dir>/alloy-backup. Files are replaced by rename,
# so games already running keep the copies they loaded. Needs mingw-w64 and bison (Homebrew), python3 and, once, the
# nettle 3.10 release tarball from ftp.gnu.org (its sources match the release; the tarball adds `configure`), the
# SDL2 release tarball from GitHub, plus the build tools and small sources build-gstreamer.sh fetches.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
[ $# -ge 2 ] || { sed -n 's/^#   \(scripts\/patch-wine-runtime.sh .*\)/usage: \1/p' "$0"; exit 2; }
tarball="$1"; shift
[ -f "$tarball" ] || { echo "No such source archive: $tarball" >&2; exit 1; }
command -v x86_64-w64-mingw32-gcc >/dev/null || { echo "mingw-w64 is needed: brew install mingw-w64" >&2; exit 1; }

work="${ALLOY_WINE_WORK:-$HOME/Library/Caches/Alloy/wine-runtime-patch}"
deps="$work/deps-x86_64"
build="$work/build"
jobs="$(sysctl -n hw.ncpu)"
mkdir -p "$work"

export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/bin:$PATH"
export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" OBJC="clang -arch x86_64"
export CFLAGS="-O2 -mmacosx-version-min=11.0" OBJCFLAGS="-O2 -mmacosx-version-min=11.0"

# Fresh sources every time, so the patches always apply to the release as shipped.
rm -rf "$work/sources"
tar -xzf "$tarball" -C "$work" sources/wine sources/gnutls sources/gstreamer sources/glib sources/freetype
src="$work/sources/wine"
for p in "$repo"/patches/wine/*.patch; do
    echo "Applying $(basename "$p")"
    patch -d "$src" -p1 --quiet < "$p"
done
version="$(awk '{print $3}' "$src/VERSION")"

nettle_tgz="$work/nettle-3.10.tar.gz"
nettle_sha=b4c518adb174e484cb4acea54118f02380c7133771e7e9beb98a0787194ee47c
if [ ! -f "$nettle_tgz" ] || [ "$(shasum -a 256 "$nettle_tgz" | cut -d' ' -f1)" != "$nettle_sha" ]; then
    echo "Downloading nettle 3.10 from ftp.gnu.org"
    curl -fsSL --max-time 300 -o "$nettle_tgz.part" https://ftp.gnu.org/gnu/nettle/nettle-3.10.tar.gz
    [ "$(shasum -a 256 "$nettle_tgz.part" | cut -d' ' -f1)" = "$nettle_sha" ] || { echo "nettle checksum mismatch" >&2; exit 1; }
    mv "$nettle_tgz.part" "$nettle_tgz"
fi
tar -xzf "$nettle_tgz" -C "$work/sources"

# Static gmp and nettle, then a shared GnuTLS that contains them.
dep() { # <name> <source-dir> <configure args...>
    local name=$1 dir=$2; shift 2
    [ -f "$deps/.built-$name" ] && return
    echo "Building $name (log: $work/dep-build/$name)"
    rm -rf "$work/dep-build/$name"; mkdir -p "$work/dep-build/$name"
    (cd "$work/dep-build/$name" &&
        "$dir/configure" --host=x86_64-apple-darwin --prefix="$deps" "$@" > configure.log 2>&1 &&
        make -j"$jobs" > make.log 2>&1 && make install > install.log 2>&1)
    touch "$deps/.built-$name"
}
dep gmp "$work/sources/gnutls/gmp" --disable-shared --enable-static --disable-assembly --disable-cxx
dep nettle "$work/sources/nettle-3.10" --disable-shared --enable-static --disable-documentation --disable-openssl \
    --with-include-path="$deps/include" --with-lib-path="$deps/lib"
NETTLE_CFLAGS="-I$deps/include" NETTLE_LIBS="$deps/lib/libnettle.a" \
HOGWEED_CFLAGS="-I$deps/include" HOGWEED_LIBS="$deps/lib/libhogweed.a" \
GMP_CFLAGS="-I$deps/include" GMP_LIBS="$deps/lib/libgmp.a" LDFLAGS="-mmacosx-version-min=11.0" \
dep gnutls "$work/sources/gnutls/gnutls" --enable-shared --disable-static --with-included-libtasn1 \
    --with-included-unistring --without-p11-kit --without-idn --without-zlib --without-brotli --without-zstd \
    --without-tpm --without-tpm2 --without-libintl-prefix --disable-nls --disable-tools --disable-cxx --disable-doc \
    --disable-tests --disable-guile --disable-libdane
gnutls_lib="$deps/lib/libgnutls.30.dylib"
# Wine dlopens it by file name, which dyld looks up in bcrypt.so's and secur32.so's rpaths (the runtime's lib folder,
# next to libfreetype). No build-machine path stays in the library.
install_name_tool -id @rpath/libgnutls.30.dylib "$gnutls_lib"

# SDL2 for winebus: shared, found the same way as GnuTLS (winebus.so's rpaths). Audio and rendering are left out;
# winebus uses its game controller, joystick and haptic parts.
sdl_version=2.32.10
sdl_tgz="$work/SDL2-$sdl_version.tar.gz"
sdl_sha=5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165
if [ ! -f "$sdl_tgz" ] || [ "$(shasum -a 256 "$sdl_tgz" | cut -d' ' -f1)" != "$sdl_sha" ]; then
    echo "Downloading SDL2 $sdl_version from GitHub"
    curl -fsSL --max-time 300 -o "$sdl_tgz.part" \
        "https://github.com/libsdl-org/SDL/releases/download/release-$sdl_version/SDL2-$sdl_version.tar.gz"
    [ "$(shasum -a 256 "$sdl_tgz.part" | cut -d' ' -f1)" = "$sdl_sha" ] || { echo "SDL2 checksum mismatch" >&2; exit 1; }
    mv "$sdl_tgz.part" "$sdl_tgz"
fi
tar -xzf "$sdl_tgz" -C "$work/sources"
# Alloy's SDL patches (patches/sdl): 0001 adds SDL_JOYSTICK_MFI=hidapi-first, which winebus asks for (Wine patch 0049),
# so PlayStation and Nintendo controllers use SDL's own drivers and wired Xbox controllers macOS's Game Controller
# framework. The build is named after the patches, so a changed patch builds SDL again.
sdl_patches_id="$(cat "$repo"/patches/sdl/*.patch | shasum -a 256 | cut -c1-12)"
for p in "$repo"/patches/sdl/*.patch; do
    echo "Applying SDL $(basename "$p")"
    patch -d "$work/sources/SDL2-$sdl_version" -p1 --quiet < "$p"
done
LDFLAGS="-mmacosx-version-min=11.0" \
dep "sdl2-$sdl_version-$sdl_patches_id" "$work/sources/SDL2-$sdl_version" --enable-shared --disable-static --disable-audio \
    --disable-render --disable-video-opengles
sdl_lib="$deps/lib/libSDL2-2.0.0.dylib"
install_name_tool -id @rpath/libSDL2-2.0.0.dylib "$sdl_lib" 2>/dev/null
codesign --force --sign - "$sdl_lib" >/dev/null 2>&1

# libinotify (inotify on top of kqueue, MIT licence) for wineserver's file-change notifications, as CrossOver's
# wineserver has: without it Wine answers "not supported" when a program watches a folder (ReadDirectoryChangesW,
# FindFirstChangeNotification), and store launchers that wait for a file to change wait for nothing. Static, so it is
# part of wineserver and no library has to be found at run time.
inotify_version=20240724
inotify_tgz="$work/libinotify-$inotify_version.tar.gz"
inotify_sha=5cc3fb7af407b17b7daa871cc98bb882716c4b5c296fadfb66bfe86c37cc599c
if [ ! -f "$inotify_tgz" ] || [ "$(shasum -a 256 "$inotify_tgz" | cut -d' ' -f1)" != "$inotify_sha" ]; then
    echo "Downloading libinotify $inotify_version from GitHub"
    curl -fsSL --max-time 300 -o "$inotify_tgz.part" \
        "https://github.com/libinotify-kqueue/libinotify-kqueue/releases/download/$inotify_version/libinotify-$inotify_version.tar.gz"
    [ "$(shasum -a 256 "$inotify_tgz.part" | cut -d' ' -f1)" = "$inotify_sha" ] || { echo "libinotify checksum mismatch" >&2; exit 1; }
    mv "$inotify_tgz.part" "$inotify_tgz"
fi
tar -xzf "$inotify_tgz" -C "$work/sources"
# Its makefile names the symbol list relative to the build folder; this build is outside the source folder.
sed -i '' 's|-export-symbols libinotify.sym|-export-symbols $(srcdir)/libinotify.sym|' "$work/sources/libinotify-$inotify_version/Makefile.in"
CFLAGS="-O2 -mmacosx-version-min=11.0" \
dep "libinotify-$inotify_version" "$work/sources/libinotify-$inotify_version" --disable-shared --enable-static

gst="$work/gstreamer/install"
if [ ! -f "$work/gstreamer/.built" ]; then
    "$repo/scripts/build-gstreamer.sh" "$work/sources" "$work/gstreamer"
    touch "$work/gstreamer/.built"
fi

# winemac and win32u need Vulkan, as in the full runtime build: configure finds MoltenVK by linking against it, so
# point it at the copy a runtime ships (only linked against here, never installed). The link lives in the work
# folder because LDFLAGS cannot hold a path with spaces, such as "Application Support".
mvk="$work/moltenvk"
rm -rf "$mvk"; mkdir -p "$mvk"
for rt in "$@"; do [ -f "${rt%/}/wine/lib/libMoltenVK.dylib" ] && { ln -s "${rt%/}/wine/lib/libMoltenVK.dylib" "$mvk/"; break; }; done
[ -e "$mvk/libMoltenVK.dylib" ] || { echo "None of the runtimes has lib/libMoltenVK.dylib, which winemac is built against" >&2; exit 1; }
# win32u loads FreeType for every TrueType font (Tahoma, the Mac's fonts). Built without it, a new environment has no
# TrueType fonts at all and DirectWrite programs (Ubisoft Connect's browser) recurse until their stack runs out. Link
# against the runtime's own libfreetype, with the headers of the same FreeType release from the source archive.
for rt in "$@"; do [ -f "${rt%/}/wine/lib/libfreetype.6.dylib" ] && { ln -s "${rt%/}/wine/lib/libfreetype.6.dylib" "$mvk/libfreetype.dylib"; break; }; done
[ -e "$mvk/libfreetype.dylib" ] || { echo "None of the runtimes has lib/libfreetype.6.dylib, which win32u is built against" >&2; exit 1; }
case "$mvk" in *" "*) echo "The work folder $work must not contain spaces (set ALLOY_WINE_WORK)" >&2; exit 1;; esac

echo "Configuring Wine $version (log: $build/configure.log)"
mkdir -p "$build"
# 32-bit libraries with SSE2 math, as in scripts/build-wine.sh (x87 math is very slow under Rosetta 2). The prefix is
# build-wine.sh's too: ntdll.so and wineserver keep it as a fallback path, so with it they build identical to the
# engine's.
(cd "$build" && i386_CFLAGS="-g -O2 -msse2 -mfpmath=sse" GNUTLS_CFLAGS="-I$deps/include" GNUTLS_LIBS="-L$deps/lib -lgnutls" \
    GSTREAMER_CFLAGS="-I$gst/include/gstreamer-1.0 -I$gst/include/glib-2.0 -I$gst/lib/glib-2.0/include" \
    GSTREAMER_LIBS="-L$gst/lib -lgstvideo-1.0 -lgstaudio-1.0 -lgsttag-1.0 -lgstbase-1.0 -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0" \
    SDL2_CFLAGS="-I$deps/include/SDL2 -D_THREAD_SAFE" SDL2_LIBS="-L$deps/lib -lSDL2" \
    INOTIFY_CFLAGS="-I$deps/include" INOTIFY_LIBS="-L$deps/lib -linotify" \
    FREETYPE_CFLAGS="-I$work/sources/freetype/include" FREETYPE_LIBS="-L$mvk -lfreetype" \
    LDFLAGS="-mmacosx-version-min=11.0 -L$mvk -Wl,-rpath,@loader_path/../../ -Wl,-rpath,@loader_path/../../external" \
    "$src/configure" --prefix=/tmp/alloy-build/install --host=x86_64-apple-darwin --enable-archs=i386,x86_64 \
    --disable-tests --without-x --without-wayland --without-alsa --without-oss --without-pulse --without-capi \
    --without-dbus \
    --without-gphoto --without-gssapi --without-krb5 --without-netapi --without-pcap --without-pcsclite \
    --without-sane --without-udev --without-unwind --without-usb --without-v4l2 --with-gstreamer \
    --with-sdl --without-cups --without-ffmpeg --with-inotify --without-opencl --with-freetype \
    --with-gnutls > configure.log 2>&1)
grep -q '^#define SONAME_LIBGNUTLS "libgnutls.30.dylib"' "$build/include/config.h" ||
    { echo "Wine's configure did not pick up GnuTLS; see $build/configure.log" >&2; exit 1; }
grep -q 'checking for gst_pad_new in -lgstreamer-1.0... yes' "$build/configure.log" ||
    { echo "Wine's configure did not pick up GStreamer; see $build/configure.log" >&2; exit 1; }
grep -q '^#define SONAME_LIBVULKAN "libMoltenVK.dylib"' "$build/include/config.h" ||
    { echo "Wine's configure did not pick up MoltenVK; see $build/configure.log" >&2; exit 1; }
grep -q '^#define SONAME_LIBFREETYPE "libfreetype.6.dylib"' "$build/include/config.h" ||
    { echo "Wine's configure did not pick up FreeType; see $build/configure.log" >&2; exit 1; }
grep -q '^#define HAVE_SYS_INOTIFY_H 1' "$build/include/config.h" ||
    { echo "Wine's configure did not pick up libinotify; see $build/configure.log" >&2; exit 1; }
grep -q '^INOTIFY_LIBS = .*-linotify' "$build/Makefile" ||
    { echo "Wine's configure could not link libinotify; see $build/config.log" >&2; exit 1; }
grep -q '^#define SONAME_LIBSDL2 "libSDL2-2.0.0.dylib"' "$build/include/config.h" ||
    { echo "Wine's configure did not pick up SDL2; see $build/configure.log" >&2; exit 1; }

echo "Building kernelbase, bcrypt, secur32, winegstreamer, winemac, winebus, ntdll, win32u, wineserver, ncrypt, combase, winecoreaudio, wined3d, mf and mfreadwrite (log: $build/make.log)"
products=(dlls/kernelbase/x86_64-windows/kernelbase.dll dlls/kernelbase/i386-windows/kernelbase.dll
          dlls/bcrypt/bcrypt.so dlls/secur32/secur32.so
          dlls/winegstreamer/x86_64-windows/winegstreamer.dll dlls/winegstreamer/i386-windows/winegstreamer.dll
          dlls/winegstreamer/winegstreamer.so dlls/winemac.drv/winemac.so dlls/winebus.sys/winebus.so
          dlls/winebus.sys/x86_64-windows/winebus.sys dlls/winebus.sys/i386-windows/winebus.sys
          dlls/ntdll/ntdll.so server/wineserver dlls/win32u/win32u.so
          dlls/ncrypt/x86_64-windows/ncrypt.dll dlls/ncrypt/i386-windows/ncrypt.dll
          dlls/combase/x86_64-windows/combase.dll dlls/combase/i386-windows/combase.dll
          dlls/winecoreaudio.drv/winecoreaudio.so
          dlls/wined3d/x86_64-windows/wined3d.dll dlls/wined3d/i386-windows/wined3d.dll
          dlls/mf/x86_64-windows/mf.dll dlls/mf/i386-windows/mf.dll
          dlls/mfreadwrite/x86_64-windows/mfreadwrite.dll dlls/mfreadwrite/i386-windows/mfreadwrite.dll
          dlls/avrt/x86_64-windows/avrt.dll dlls/avrt/i386-windows/avrt.dll
          dlls/d3d10core/x86_64-windows/d3d10core.dll dlls/crypt32/crypt32.so)
# Every library that carries FAudio (patch 0040: its mixing and streaming threads get their priorities).
faudio_dlls=()
for d in "$src"/dlls/xaudio* "$src"/dlls/xactengine* "$src"/dlls/xapofx* "$src"/dlls/x3daudio*; do
    [ -f "$d/Makefile.in" ] || continue
    faudio_dlls+=("$(basename "$d")")
    products+=("dlls/$(basename "$d")/x86_64-windows/$(basename "$d").dll" "dlls/$(basename "$d")/i386-windows/$(basename "$d").dll")
done
make -C "$build" -j"$jobs" "${products[@]}" > "$build/make.log" 2>&1 ||
    { grep -m10 -E " error:|\*\*\*" "$build/make.log" >&2; echo "Build failed; see $build/make.log" >&2; exit 1; }

# install <runtime-dir> <built file> <path inside the runtime>
install_file() {
    local rt=$1 new=$2 target="$1/wine/$3" backup="$1/alloy-backup/$3"
    if [ -f "$target" ] && cmp -s "$new" "$target"; then echo "  $3: already current"; return; fi
    if [ -f "$target" ] && [ ! -f "$backup" ]; then mkdir -p "$(dirname "$backup")"; cp -p "$target" "$backup"; fi
    cp "$new" "$target.alloy-new"
    mv -f "$target.alloy-new" "$target"
    echo "  $3: installed"
}

for rt in "$@"; do
    rt="${rt%/}"
    lib="$rt/wine/lib/wine"
    if [ ! -f "$rt/alloy-runtime.json" ] || [ ! -f "$lib/x86_64-windows/kernelbase.dll" ]; then
        echo "Skipping $rt: not an Alloy-managed runtime" >&2; continue
    fi
    # Files from another Wine tree would not match this runtime's ntdll, so only CrossOver-source builds of the same
    # version are changed. Their kernelbase carries CodeWeavers' Epic launcher message.
    if ! "$rt/wine/bin/wine" --version 2>/dev/null | grep -qx "wine-$version" ||
       ! LC_ALL=C grep -q -a "HACK: moving EpicGamesLauncher.exe" "$lib/x86_64-windows/kernelbase.dll"; then
        echo "Skipping $rt: not built from CrossOver's Wine $version sources" >&2; continue
    fi
    echo "$(basename "$rt"):"
    install_file "$rt" "$build/dlls/kernelbase/x86_64-windows/kernelbase.dll" lib/wine/x86_64-windows/kernelbase.dll
    # Wine's own d3d10core, kept beside the engine's: Alloy puts it in the D3DMetal copy, where the engine's can't work
    # (it needs D3D11CoreCreateDevice, which D3DMetal's d3d11 lacks; Direct2D programs then stop at start).
    install_file "$rt" "$build/dlls/d3d10core/x86_64-windows/d3d10core.dll" lib/wine/x86_64-windows/d3d10core-wine.dll
    install_file "$rt" "$build/dlls/kernelbase/i386-windows/kernelbase.dll" lib/wine/i386-windows/kernelbase.dll
    install_file "$rt" "$build/dlls/bcrypt/bcrypt.so" lib/wine/x86_64-unix/bcrypt.so
    install_file "$rt" "$build/dlls/secur32/secur32.so" lib/wine/x86_64-unix/secur32.so
    # crypt32's Unix side with GnuTLS: importing and exporting a certificate with its key (PFX) needs it.
    install_file "$rt" "$build/dlls/crypt32/crypt32.so" lib/wine/x86_64-unix/crypt32.so
    install_file "$rt" "$gnutls_lib" lib/libgnutls.30.dylib
    install_file "$rt" "$build/dlls/winegstreamer/x86_64-windows/winegstreamer.dll" lib/wine/x86_64-windows/winegstreamer.dll
    install_file "$rt" "$build/dlls/winegstreamer/i386-windows/winegstreamer.dll" lib/wine/i386-windows/winegstreamer.dll
    install_file "$rt" "$build/dlls/winegstreamer/winegstreamer.so" lib/wine/x86_64-unix/winegstreamer.so
    install_file "$rt" "$build/dlls/winemac.drv/winemac.so" lib/wine/x86_64-unix/winemac.so
    install_file "$rt" "$sdl_lib" lib/libSDL2-2.0.0.dylib
    install_file "$rt" "$build/dlls/winebus.sys/winebus.so" lib/wine/x86_64-unix/winebus.so
    install_file "$rt" "$build/dlls/winebus.sys/x86_64-windows/winebus.sys" lib/wine/x86_64-windows/winebus.sys
    install_file "$rt" "$build/dlls/winebus.sys/i386-windows/winebus.sys" lib/wine/i386-windows/winebus.sys
    install_file "$rt" "$build/dlls/ntdll/ntdll.so" lib/wine/x86_64-unix/ntdll.so
    install_file "$rt" "$build/dlls/win32u/win32u.so" lib/wine/x86_64-unix/win32u.so
    install_file "$rt" "$build/server/wineserver" bin/wineserver
    install_file "$rt" "$build/dlls/ncrypt/x86_64-windows/ncrypt.dll" lib/wine/x86_64-windows/ncrypt.dll
    install_file "$rt" "$build/dlls/ncrypt/i386-windows/ncrypt.dll" lib/wine/i386-windows/ncrypt.dll
    install_file "$rt" "$build/dlls/combase/x86_64-windows/combase.dll" lib/wine/x86_64-windows/combase.dll
    install_file "$rt" "$build/dlls/combase/i386-windows/combase.dll" lib/wine/i386-windows/combase.dll
    install_file "$rt" "$build/dlls/winecoreaudio.drv/winecoreaudio.so" lib/wine/x86_64-unix/winecoreaudio.so
    install_file "$rt" "$build/dlls/wined3d/x86_64-windows/wined3d.dll" lib/wine/x86_64-windows/wined3d.dll
    install_file "$rt" "$build/dlls/wined3d/i386-windows/wined3d.dll" lib/wine/i386-windows/wined3d.dll
    install_file "$rt" "$build/dlls/mf/x86_64-windows/mf.dll" lib/wine/x86_64-windows/mf.dll
    install_file "$rt" "$build/dlls/mf/i386-windows/mf.dll" lib/wine/i386-windows/mf.dll
    install_file "$rt" "$build/dlls/mfreadwrite/x86_64-windows/mfreadwrite.dll" lib/wine/x86_64-windows/mfreadwrite.dll
    install_file "$rt" "$build/dlls/mfreadwrite/i386-windows/mfreadwrite.dll" lib/wine/i386-windows/mfreadwrite.dll
    install_file "$rt" "$build/dlls/avrt/x86_64-windows/avrt.dll" lib/wine/x86_64-windows/avrt.dll
    install_file "$rt" "$build/dlls/avrt/i386-windows/avrt.dll" lib/wine/i386-windows/avrt.dll
    for d in "${faudio_dlls[@]}"; do
        for arch in x86_64-windows i386-windows; do
            [ -f "$rt/wine/lib/wine/$arch/$d.dll" ] && install_file "$rt" "$build/dlls/$d/$arch/$d.dll" "lib/wine/$arch/$d.dll"
        done
    done
    # GLib and GStreamer next to libgnutls (winegstreamer.so's rpath), plugins in lib/gstreamer-1.0, which Alloy
    # passes to GStreamer as its plugin path. Only real files are copied; the libraries refer to each other by name.
    mkdir -p "$rt/wine/lib/gstreamer-1.0"
    for f in "$gst"/lib/*.dylib; do [ -L "$f" ] || install_file "$rt" "$f" "lib/$(basename "$f")" >/dev/null; done
    for f in "$gst"/lib/gstreamer-1.0/*.dylib; do install_file "$rt" "$f" "lib/gstreamer-1.0/$(basename "$f")" >/dev/null; done
    echo "  GStreamer: $(ls "$rt/wine/lib/gstreamer-1.0" | grep -c '\.dylib$') plugins"
done
