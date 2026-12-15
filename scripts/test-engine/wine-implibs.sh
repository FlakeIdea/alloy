#!/bin/bash
# The parts of CrossOver 26.3's Wine that DXMT links against: libwinecrt0.a, libntdll.a and libdbghelp.a (64- and
# 32-bit) and winebuild, which marks DXMT's DLLs as Wine builtins. A partial build of the sources with patches/wine.
#
#   scripts/test-engine/wine-implibs.sh <crossover-sources-26.3.tar.gz> <work-dir>
#
# Needs Homebrew's bison and flex, and mingw-w64. The Wine build folder is <work-dir>/build.
set -euo pipefail
[ $# -eq 2 ] || { sed -n 2,7p "$0"; exit 2; }
tarball="$1" work="$2"
patches="$(cd "$(dirname "$0")/../../patches/wine" && pwd)"
[ -f "$tarball" ] || { echo "No such file: $tarball" >&2; exit 2; }
src="$work/src" build="$work/build"
rm -rf "$src" "$build"; mkdir -p "$src" "$build"
echo "[$(date +%T)] unpacking"
tar -xzf "$tarball" -C "$src" sources/wine
for p in "$patches"/*.patch; do patch -d "$src/sources/wine" -p1 --quiet < "$p"; done
export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:/opt/homebrew/bin:$PATH"
export CC="clang -arch x86_64" CXX="clang++ -arch x86_64" OBJC="clang -arch x86_64"
export CFLAGS="-O2 -mmacosx-version-min=11.0" OBJCFLAGS="-O2 -mmacosx-version-min=11.0"
cd "$build"
echo "[$(date +%T)] configuring"
"$src/sources/wine/configure" --host=x86_64-apple-darwin --enable-archs=i386,x86_64 --disable-tests \
  --without-x --without-wayland --without-alsa --without-oss --without-pulse --without-capi --without-dbus \
  --without-gphoto --without-gssapi --without-krb5 --without-netapi --without-pcap --without-pcsclite --without-sane \
  --without-udev --without-unwind --without-usb --without-v4l2 --without-gstreamer --without-gnutls --without-sdl \
  --without-cups --without-ffmpeg --without-inotify --without-opencl --without-freetype --without-vulkan \
  --without-opengl > "$work/configure.log" 2>&1 || { tail -30 "$work/configure.log"; exit 1; }
targets=()
for lib in winecrt0 ntdll dbghelp; do
  for arch in x86_64 i386; do targets+=("dlls/$lib/$arch-windows/lib$lib.a"); done
done
echo "[$(date +%T)] making ${targets[*]} tools/winebuild/winebuild"
make -j"$(sysctl -n hw.ncpu)" "${targets[@]}" tools/winebuild/winebuild > "$work/make.log" 2>&1 \
  || { tail -40 "$work/make.log"; exit 1; }
ls -la "${targets[@]}" tools/winebuild/winebuild
echo "[$(date +%T)] done: $build"
