#!/bin/zsh
# Builds DXMT main's d3d12.dll (64-bit, -Denable_d3d12=true) and d3d11.dll (64- and 32-bit) with patches/dxmt-main.
#
#   scripts/test-engine/build-dxmt-main.sh <dxmt-main-checkout> <wine-build-dir> <ci-d3d11.dll> <out-dir>
#
# <wine-build-dir> is from wine-implibs.sh. <ci-d3d11.dll> is the 64-bit d3d11.dll from DXMT's CI build of the same
# commit: without Xcode's Metal toolchain, dxmt_command.metallib is taken from it instead of compiled, so the Metal
# code is exactly DXMT's. Needs mingw-w64 (x86_64 and i686), meson >= 1.3 and ninja on PATH, and the checkout's
# submodules. Writes <out-dir>/x86_64-windows/{d3d11,d3d12}.dll and <out-dir>/i386-windows/d3d11.dll, stripped and
# marked as Wine builtins, with no paths from this Mac in them.
set -eu
[ $# -eq 4 ] || { sed -n 2,10p "$0"; exit 2; }
src=${1:A} wine=${2:A} ci=${3:A} out=$4
here=${0:A:h}
[ -f "$src/meson.build" ] || { echo "No DXMT checkout in $src" >&2; exit 2; }
[ -x "$wine/tools/winebuild/winebuild" ] || { echo "No tools/winebuild/winebuild in $wine" >&2; exit 2; }
[ -f "$ci" ] || { echo "No such file: $ci" >&2; exit 2; }
patches=("$here/../../patches/dxmt-main/"*.patch)
# A later patch may change lines an earlier one added, so which patches the checkout already has is decided for the
# series: its files are compared with HEAD plus the first k patches (all of them first, then fewer), and the patches
# after those k are applied. A checkout with changes of its own is checked patch by patch, as before.
touched=(${(u)${(f)"$(for p in $patches; do git -C "$src" apply --numstat "$p" | cut -f3-; done)"}})
idx=$(mktemp "${TMPDIR:-/tmp}/dxmt-main-index.XXXXXX")
have=-1
for (( k = ${#patches}; k >= 0 && have < 0; k-- )); do
  rm -f "$idx"; GIT_INDEX_FILE=$idx git -C "$src" read-tree HEAD
  ok=1
  for p in ${patches[1,k]}; do GIT_INDEX_FILE=$idx git -C "$src" apply --cached "$p" 2>/dev/null || { ok=0; break; }; done
  for f in $touched; do
    (( ok )) || break
    want=$(GIT_INDEX_FILE=$idx git -C "$src" ls-files -s -- ":(literal)$f" | cut -d' ' -f2)
    got=; [ -e "$src/$f" ] && got=$(git -C "$src" hash-object -- "$src/$f")
    [ "$want" = "$got" ] || ok=0
  done
  (( ok )) && have=$k
done
rm -f "$idx"
if (( have >= 0 )); then
  for p in ${patches[1,have]}; do echo "Already applied: ${p:t}"; done
  for p in ${patches[have+1,-1]}; do git -C "$src" apply "$p"; echo "Applied ${p:t}"; done
else
  echo "$src has changes of its own besides the patches; checking them one by one"
  for p in $patches; do
    if git -C "$src" apply --check "$p" 2>/dev/null; then git -C "$src" apply "$p"; echo "Applied ${p:t}"
    elif git -C "$src" apply --check --reverse "$p" 2>/dev/null; then echo "Already applied: ${p:t}"
    else echo "${p:t} does not apply to $src" >&2; exit 1; fi
  done
fi
mkdir -p "$out"; out=${out:A}
work=$(mktemp -d "${TMPDIR:-/tmp}/dxmt-main-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/nollvm/include" "$work/nollvm/lib"

# A metallib starts with "MTLB" and holds its own size at offset 16.
python3 -I - "$ci" "$work/dxmt_command.metallib" <<'PY'
import struct, sys
data = open(sys.argv[1], 'rb').read()
i = data.find(b'MTLB\x01\x80')
assert i >= 0 and data.find(b'MTLB\x01\x80', i + 1) < 0, "expected exactly one Metal library"
size = struct.unpack_from('<Q', data, i + 16)[0]
assert 0 < size <= len(data) - i
open(sys.argv[2], 'wb').write(data[i:i + size])
print("dxmt_command.metallib from the CI d3d11.dll: %d bytes" % size)
PY
# Stands in for xcrun during the build only: `metallib` gives the library above, `metal` an empty object.
cat > "$work/bin/xcrun" <<XC
#!/bin/sh
out=""; mode=""; prev=""
for a in "\$@"; do
  [ "\$prev" = "-o" ] && out="\$a"
  case "\$a" in metallib) mode=lib;; metal) [ -z "\$mode" ] && mode=ir;; esac
  prev="\$a"
done
[ -n "\$out" ] || exec /usr/bin/xcrun "\$@"
if [ "\$mode" = lib ]; then cp "$work/dxmt_command.metallib" "\$out"; else : > "\$out"; fi
XC
chmod +x "$work/bin/xcrun"
export PATH="$work/bin:$PATH"
map="-ffile-prefix-map=${src:h}=/build"
for bits arch strip targets in \
    64 x86_64 x86_64-w64-mingw32-strip "src/d3d12/d3d12.dll src/d3d11/d3d11.dll" \
    32 i386 i686-w64-mingw32-strip "src/d3d11/d3d11.dll"; do
  extra=(); [ $bits = 64 ] && extra=(-Denable_d3d12=true)
  echo "[$(date +%T)] meson setup $bits-bit"
  meson setup --cross-file "$src/build-win$bits.txt" -Dwine_build_path="$wine" -Dnative_llvm_path="$work/nollvm" \
    -Dc_args="$map" -Dcpp_args="$map" $extra "$work/build$bits" "$src" --buildtype release > "$work/setup$bits.log" 2>&1 \
    || { tail -30 "$work/setup$bits.log"; exit 1; }
  echo "[$(date +%T)] ninja $bits-bit: $targets"
  ninja -C "$work/build$bits" ${=targets} > "$work/ninja$bits.log" 2>&1 \
    || { grep -E "error|Error" "$work/ninja$bits.log" | head -30; tail -15 "$work/ninja$bits.log"; exit 1; }
  mkdir -p "$out/$arch-windows"
  for t in ${=targets}; do
    cp "$work/build$bits/$t" "$out/$arch-windows/"
    $strip "$out/$arch-windows/${t:t}"
    "$wine/tools/winebuild/winebuild" --builtin "$out/$arch-windows/${t:t}"
  done
done
ls -la "$out"/*/
echo "[$(date +%T)] done"
