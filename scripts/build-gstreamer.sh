#!/bin/zsh
# Builds the x86_64 GLib + GStreamer that Wine's winegstreamer needs to play videos (Media Foundation, DirectShow),
# from the GStreamer 1.24 and GLib 2.78 sources in CrossOver's source release. Only the plugins CrossOver ships are
# built; H.264/HEVC and AAC decoding use Apple's VideoToolbox and AudioToolbox (the applemedia plugin).
#
# One decoder is added to that set: Windows Media Audio 1 and 2 (the sound of xWMA files in XAudio2 games, and of
# .wma files). macOS has no decoder for it and GStreamer's only one is FFmpeg's, through gst-libav (in the
# release's GStreamer sources). FFmpeg is built LGPL-only (no --enable-gpl, no --enable-nonfree) with every component
# off except those two decoders, as shared libraries beside GStreamer's. FFmpeg's source is not in CrossOver's
# release: its release archive is fetched from ffmpeg.org once (10 MB) and checked against the checksum below.
#
#   scripts/build-gstreamer.sh <extracted-sources-dir> <work-dir>
#   ALLOY_GST_SEED=<an earlier build's gst-src>   take the small fetched sources from there instead of the network
#
# <extracted-sources-dir> holds sources/gstreamer and sources/glib. The result is <work-dir>/install, with every
# library referring to the others through @rpath. Needs python3 and Rosetta. Downloads, once: meson, ninja and
# setuptools from PyPI, the small sources meson pins for GLib (pcre2, libffi, proxy-libintl, gvdb), and FFmpeg's
# release archive.
set -euo pipefail

[ $# -eq 2 ] || { sed -n '12,12p' "$0"; exit 2; }
src="$1" work="$2"
[ -d "$src/gstreamer" ] && [ -d "$src/glib" ] || { echo "No gstreamer and glib folders in $src" >&2; exit 1; }
mkdir -p "$work"
venv="$work/meson-venv" tree="$work/gst-src" build="$work/gst-build" install="$work/install"

# meson runs under Rosetta (arch -x86_64), so its Python must contain x86_64 code: Python.org's universal build or
# Apple's, not Homebrew's arm64-only one that may come first on the PATH. A venv made from an arm64-only Python is
# made again.
has_x86() { lipo -archs "$1" 2>/dev/null | grep -qw x86_64; }
if [ -x "$venv/bin/python3" ] && ! has_x86 "$venv/bin/python3"; then rm -rf "$venv"; fi
if [ ! -x "$venv/bin/meson" ]; then
    py=""
    for c in /Library/Frameworks/Python.framework/Versions/Current/bin/python3 $(which -a python3) /usr/bin/python3; do
        if [ -x "$c" ] && has_x86 "$c"; then py="$c"; break; fi
    done
    [ -n "$py" ] || { echo "No python3 with x86_64 code found (install Python from python.org)" >&2; exit 1; }
    echo "Setting up meson and ninja (from PyPI, with $py)"
    "$py" -m venv "$venv"
    # setuptools provides distutils, which GLib 2.78's gdbus-codegen still imports on Python 3.12 and later.
    "$venv/bin/python3" -I -m pip install -q meson==1.12.1 ninja==1.13.2 setuptools
fi
export PATH="$venv/bin:/usr/bin:/bin:/usr/sbin:/sbin" MACOSX_DEPLOYMENT_TARGET=11.0
# Python.org builds do not use the macOS keychain; meson's downloads still verify certificates, against this bundle.
[ -f /etc/ssl/cert.pem ] && export SSL_CERT_FILE=/etc/ssl/cert.pem

# FFmpeg: only the WMA 1 and 2 decoders. The prefix is a made-up neutral one (FFmpeg keeps its configure line in the
# libraries); the files are taken from the DESTDIR copy.
ffmpeg_version=6.1.7
ffmpeg_sha=bda602e66efa78163a8c6d3280b984f75e680d6fe4d521761fa8d72c816e2e08
ffmpeg_txz="$work/ffmpeg-$ffmpeg_version.tar.xz" ffsrc="$work/ffmpeg-src" ffout="$work/ffmpeg-out"
if [ ! -f "$ffmpeg_txz" ]; then
    echo "Fetching FFmpeg $ffmpeg_version (10 MB, from ffmpeg.org)"
    curl -fsSL -o "$ffmpeg_txz.part" "https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz"
    mv "$ffmpeg_txz.part" "$ffmpeg_txz"
fi
[ "$(shasum -a 256 "$ffmpeg_txz" | awk '{print $1}')" = "$ffmpeg_sha" ] ||
    { echo "$ffmpeg_txz does not match the expected checksum" >&2; exit 1; }
rm -rf "$ffsrc" "$ffout"; mkdir -p "$ffsrc"
tar -xJf "$ffmpeg_txz" -C "$ffsrc" --strip-components 1
echo "Building FFmpeg's WMA decoders (log: $work/ffmpeg.log)"
(
    cd "$ffsrc"
    arch -x86_64 ./configure --prefix=/ffmpeg --install-name-dir=@rpath --disable-everything --disable-autodetect \
        --disable-programs --disable-doc --disable-network --disable-debug --disable-static --enable-shared \
        --disable-x86asm --disable-avdevice --disable-swscale --disable-swresample --disable-postproc \
        --enable-decoder=wmav1 --enable-decoder=wmav2 \
        --extra-cflags=-mmacosx-version-min=11.0 --extra-ldflags='-mmacosx-version-min=11.0 -Wl,-rpath,@loader_path'
    # The licence FFmpeg's configure worked out for this set of options. Anything else must not be built.
    grep -qx '#define FFMPEG_LICENSE "LGPL version 2.1 or later"' config.h ||
        { echo "FFmpeg did not configure as LGPL 2.1 or later" >&2; exit 1; }
    arch -x86_64 make -j"$(sysctl -n hw.ncpu)"
    arch -x86_64 make install DESTDIR="$ffout"
) > "$work/ffmpeg.log" 2>&1 || { tail -30 "$work/ffmpeg.log"; exit 1; }

rm -rf "$tree" "$build" "$install"
cp -R "$src/gstreamer" "$tree"
# gst-libav looks for FFmpeg as the subproject "FFmpeg" (the release has only a download pointer for a meson port of
# it). Give it the libraries just built instead.
ffsub="$tree/subprojects/FFmpeg" fflibs=()
rm -f "$tree/subprojects/FFmpeg.wrap"; mkdir -p "$ffsub/lib"
cp -R "$ffout/ffmpeg/include" "$ffsub/include"
{
    echo "project('FFmpeg', 'c', version: '$ffmpeg_version', license: 'LGPL-2.1-or-later')"
    echo "inc = include_directories('include')"
    echo "libdir = meson.current_source_dir() / 'lib'"
    for l in avutil avcodec avformat avfilter; do
        ver="$(sed -n 's/^Version: //p' "$ffout/ffmpeg/lib/pkgconfig/lib$l.pc")"
        cp -L "$ffout/ffmpeg/lib/lib$l.${ver%%.*}.dylib" "$ffsub/lib/"
        ln -s "lib$l.${ver%%.*}.dylib" "$ffsub/lib/lib$l.dylib"
        fflibs+=("$ffsub/lib/lib$l.${ver%%.*}.dylib")
        echo "lib${l}_dep = declare_dependency(include_directories: inc, link_args: ['-L' + libdir, '-l$l'], version: '$ver')"
    done
} > "$ffsub/meson.build"
rm -rf "$tree/subprojects/glib"; cp -R "$src/glib" "$tree/subprojects/glib"
# Use the release's GLib as it is (the monorepo's wrap would download 2.78.3), and GLib's proxy-libintl wrap: the
# monorepo's copy lacks the [provide] line GLib's fallback looks for.
cat > "$tree/subprojects/glib.wrap" <<'EOF'
[wrap-file]
directory = glib

[provide]
dependency_names = gthread-2.0, gobject-2.0, gmodule-no-export-2.0, gmodule-export-2.0, gmodule-2.0, glib-2.0, gio-2.0, gio-unix-2.0
program_names = glib-genmarshal, glib-mkenums, glib-compile-schemas, glib-compile-resources, gio-querymodules, gdbus-codegen
EOF
cp "$src/glib/subprojects/proxy-libintl.wrap" "$tree/subprojects/proxy-libintl.wrap"
# The release has gvdb as an empty submodule folder; without it meson fetches the pinned revision.
rmdir "$tree/subprojects/glib/subprojects/gvdb" 2>/dev/null || true
# On a poor connection the small sources meson fetches (libffi, pcre2, proxy-libintl, gvdb) can come from an earlier
# build's tree instead: ALLOY_GST_SEED=<that build's gst-src folder>. They are the same pinned versions.
if [ -n "${ALLOY_GST_SEED:-}" ]; then
    for d in gvdb libffi pcre2-10.42 proxy-libintl packagecache; do
        if [ -d "$ALLOY_GST_SEED/subprojects/$d" ] && [ ! -e "$tree/subprojects/$d" ]; then
            cp -R "$ALLOY_GST_SEED/subprojects/$d" "$tree/subprojects/$d"
        fi
    done
fi

echo "Configuring GStreamer (log: $work/setup.log)"
cd "$tree"
arch -x86_64 meson setup "$build" --prefix="$install" --libdir=lib --buildtype=release --force-fallback-for=FFmpeg \
  -Ddefault_library=shared -Dauto_features=disabled \
  "-Dc_link_args=['-Wl,-rpath,@loader_path','-Wl,-rpath,@loader_path/..']" \
  "-Dobjc_link_args=['-Wl,-rpath,@loader_path','-Wl,-rpath,@loader_path/..']" \
  -Dbase=enabled -Dgood=enabled -Dbad=enabled -Dugly=disabled -Dlibav=enabled -Ddevtools=disabled -Dges=disabled \
  -Drtsp_server=disabled -Drs=disabled -Dgst-examples=disabled -Dpython=disabled -Dtls=disabled -Dlibnice=disabled \
  -Dgpl=disabled -Dtests=disabled -Dtools=disabled -Dexamples=disabled -Dintrospection=disabled -Dnls=disabled \
  -Dorc=disabled -Ddoc=disabled -Dgtk_doc=disabled -Dqt5=disabled -Dqt6=disabled -Dwebrtc=disabled \
  -Dglib:tests=false -Dglib:installed_tests=false -Dglib:xattr=false -Dglib:dtrace=false -Dglib:systemtap=false \
  -Dglib:man=false -Dglib:libelf=disabled -Dglib:sysprof=disabled -Dglib:selinux=disabled -Dglib:libmount=disabled \
  -Dgstreamer:ptp-helper=disabled -Dgstreamer:check=disabled -Dgstreamer:libunwind=disabled -Dgstreamer:libdw=disabled \
  -Dgstreamer:bash-completion=disabled -Dgstreamer:coretracers=disabled -Dgstreamer:registry=true \
  -Dgst-plugins-base:app=enabled -Dgst-plugins-base:audioconvert=enabled -Dgst-plugins-base:audioresample=enabled \
  -Dgst-plugins-base:playback=enabled -Dgst-plugins-base:typefind=enabled -Dgst-plugins-base:videoconvertscale=enabled \
  -Dgst-plugins-base:pbtypes=enabled -Dgst-plugins-base:volume=enabled \
  -Dgst-plugins-base:gl=enabled "-Dgst-plugins-base:gl_api=['opengl']" "-Dgst-plugins-base:gl_platform=['cgl']" \
  "-Dgst-plugins-base:gl_winsys=['cocoa']" \
  -Dgst-plugins-good:isomp4=enabled -Dgst-plugins-good:audioparsers=enabled -Dgst-plugins-good:wavparse=enabled \
  -Dgst-plugins-good:id3demux=enabled -Dgst-plugins-good:avi=enabled -Dgst-plugins-good:deinterlace=enabled \
  -Dgst-plugins-good:videofilter=enabled \
  -Dgst-plugins-bad:applemedia=enabled -Dgst-plugins-bad:gl=enabled -Dgst-plugins-bad:videoparsers=enabled \
  > "$work/setup.log" 2>&1 || { tail -30 "$work/setup.log"; exit 1; }

echo "Building GStreamer (log: $work/build.log)"
arch -x86_64 ninja -C "$build" > "$work/build.log" 2>&1 || { grep -m10 -E 'error:|FAILED|Undefined' "$work/build.log"; exit 1; }
arch -x86_64 ninja -C "$build" install > "$work/install.log" 2>&1 || { tail -20 "$work/install.log"; exit 1; }

# FFmpeg's libraries beside GStreamer's, with the licence texts of the two additions.
cp "${fflibs[@]}" "$install/lib/"
mkdir -p "$install/share/licenses/ffmpeg" "$install/share/licenses/gst-libav"
cp "$ffsrc/COPYING.LGPLv2.1" "$ffsrc/LICENSE.md" "$install/share/licenses/ffmpeg/"
cp "$tree/subprojects/gst-libav/COPYING" "$install/share/licenses/gst-libav/"
[ -f "$install/lib/gstreamer-1.0/libgstlibav.dylib" ] || { echo "The WMA decoder plugin was not built" >&2; exit 1; }

# meson records absolute install names; make every library find the others next to it (or one folder up, for plugins).
for f in "$install"/lib/*.dylib(.N) "$install"/lib/gstreamer-1.0/*.dylib(.N); do
    args=(-id "@rpath/${f:t}")
    for dep in ${(f)"$(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep "^$install/lib/" || true)"}; do
        [ -n "$dep" ] && args+=(-change "$dep" "@rpath/${dep:t}")
    done
    install_name_tool "${args[@]}" "$f" 2>/dev/null
    codesign -f -s - "$f" 2>/dev/null
done
if otool -L "$install"/lib/*.dylib(.N) "$install"/lib/gstreamer-1.0/*.dylib(.N) | grep -v ':$' | grep -q "$install"; then
    echo "Some libraries still refer to $install" >&2; exit 1
fi
echo "GStreamer: $(ls "$install/lib/gstreamer-1.0" | grep -c '\.dylib$') plugins in $install"
