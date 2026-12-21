#!/bin/bash
# Alloy Game Engine DirectX 1–12, the test engine: an APFS clone of a released engine with DXMT main's files in place of v0.80's.
#
#   scripts/test-engine/make-test-engine.sh <engine-folder> <dxmt-main-checkout> <ci-x86_64> <ci-x86> <built> <dest>
#
# <ci-x86_64> and <ci-x86> are DXMT's CI build of the checkout's commit, unzipped (they hold x86_64-windows and
# x86_64-unix, and i386-windows). <built> is build-dxmt-main.sh's output folder. The engine folder is only read.
# Patches 0015, 0016, 0020, 0021 and 0023 ask airconv (inside winemetal.so) for options DXMT's CI winemetal.so doesn't
# have; the D3D12 tree's has them (commits 5b679f3, e54566f, 6dbf3c4 and 4acab86, built with build-winemetal-pm.sh).
# Give its path in ALLOY_WINEMETAL_SO; without it the CI one is used, and those fixes do nothing (the pipelines stay
# refused).
# The test engine has no alloy-package.json, so Alloy never offers to update or remove it.
set -euo pipefail
[ $# -eq 6 ] || { sed -n 2,11p "$0"; exit 2; }
base="$1" dxmt="$2" ci64="$3" ci32="$4" built="$5" dest="$6"
here="$(cd "$(dirname "$0")" && pwd)"
[ -x "$base/wine/bin/wine" ] || { echo "No engine in $base" >&2; exit 2; }
[ -f "$dxmt/LICENSE" ] || { echo "No DXMT checkout in $dxmt" >&2; exit 2; }
[ ! -e "$dest" ] || { echo "$dest already exists" >&2; exit 1; }
commit=$(git -C "$dxmt" rev-parse --short=7 HEAD)
mkdir -p "$dest"
cp -cpR "$base/wine" "$dest/wine"
cp -cpR "$base/licenses" "$dest/licenses"
# The base engine's D3DMetal copy (D3DMetalCompanion), when it has one: the test engine's Wine is the base engine's,
# so the copy's stamp matches and D3DMetal games keep D3DMetal. Without it, Alloy Test's first look at its engines
# would move them to DXMT before it adds D3DMetal itself. Like the original, it never leaves this Mac.
if [ -d "$base/d3dmetal" ]; then cp -cpR "$base/d3dmetal" "$dest/d3dmetal"; fi
lib="$dest/wine/lib/wine"
# Downloaded files carry quarantine; the engine's own files don't.
put() { rm -f "$2"; cp "$1" "$2"; xattr -d com.apple.quarantine "$2" 2>/dev/null || true; xattr -d com.apple.provenance "$2" 2>/dev/null || true; }
for f in d3d10core dxgi nvapi64 nvngx winemetal; do put "$ci64/x86_64-windows/$f.dll" "$lib/x86_64-windows/$f.dll"; done
for f in d3d10core dxgi winemetal; do put "$ci32/i386-windows/$f.dll" "$lib/i386-windows/$f.dll"; done
if [ -n "${ALLOY_WINEMETAL_SO:-}" ]; then
  [ -f "$ALLOY_WINEMETAL_SO" ] || { echo "No file at ALLOY_WINEMETAL_SO=$ALLOY_WINEMETAL_SO" >&2; exit 2; }
  put "$ALLOY_WINEMETAL_SO" "$lib/x86_64-unix/winemetal.so"
else
  echo "warning: DXMT CI's winemetal.so; patches 0015, 0016, 0020, 0021 and 0023 need the D3D12 tree's (set ALLOY_WINEMETAL_SO)" >&2
  put "$ci64/x86_64-unix/winemetal.so" "$lib/x86_64-unix/winemetal.so"
fi
put "$built/x86_64-windows/d3d11.dll" "$lib/x86_64-windows/d3d11.dll"
put "$built/i386-windows/d3d11.dll" "$lib/i386-windows/d3d11.dll"
# DXMT's d3d12 replaces Wine's (vkd3d over MoltenVK) in this engine only.
put "$built/x86_64-windows/d3d12.dll" "$lib/x86_64-windows/d3d12.dll"
rm -rf "$dest/licenses/dxmt"; mkdir -p "$dest/licenses/dxmt"
cp "$dxmt/LICENSE" "$dxmt/COPYING.LIB" "$dxmt/LICENSE.OLD" "$here/../../patches/dxmt-main/"*.patch "$dest/licenses/dxmt/"
cat > "$dest/licenses/dxmt/README.md" <<MD
DXMT (https://github.com/3Shain/dxmt) main at $commit, LGPL-2.1 (LICENSE, COPYING.LIB; LICENSE.OLD for code from
before the licence change).

- d3d10core, dxgi, winemetal (64- and 32-bit), nvapi64 and nvngx: DXMT's own CI build of that commit, unchanged.
  winemetal.so: the same, or, when ALLOY_WINEMETAL_SO was given, Alloy's D3D12 tree's build (airconv options that
  patches 0015, 0016, 0020, 0021 and 0023 use).
- d3d11.dll (64- and 32-bit) and d3d12.dll (64-bit, built with -Denable_d3d12=true, DXMT's experimental DirectX 12):
  built from that commit with the patches here. 0001 and 0003 change d3d11; 0004 makes d3d12 write a line to the
  log when it creates a device, or fails to; 0005 gives d3d12's command lists versions 3 and 4 (render passes
  emulated, no ray tracing); 0006 and 0007 answer calls that Unreal Engine 4.27 treats as fatal when they fail
  (pipeline libraries, cached blobs, the queue clock); 0008 writes presented-frame counts to the log.

Alloy Game Engine DirectX 1–12, a test engine: not published.
MD
python3 -I - "$base/alloy-runtime.json" "$dest/alloy-runtime.json" "$commit" <<'PY'
import json, sys, time
m = json.load(open(sys.argv[1]))
m["name"] = "Alloy Game Engine DirectX 1–12"
m["d3dMetalSource"] = "https://github.com/3Shain/dxmt/commit/%s (main), d3d12 built with -Denable_d3d12=true" % sys.argv[3]
m["translationLayer"] = "dxmt"
m["createdAt"] = time.time() - 978307200
json.dump(m, open(sys.argv[2], "w"), indent=2)
PY
echo "made $dest"; du -sh "$dest"
