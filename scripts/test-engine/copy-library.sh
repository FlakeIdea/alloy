#!/bin/bash
# Gives Alloy Test a copy of the regular Alloy's library: games, environments, artwork, the kept D3DMetal files and
# settings, as APFS clones (no extra disk space until a copy changes). Saved paths, including the ones in each
# environment's Windows registry, are pointed at Alloy Test's folder, and the regular Alloy's engines at the test
# engine, so nothing in the copy reaches back into the regular Alloy's folder, which is only read.
#
#   scripts/test-engine/copy-library.sh <test-engine-folder-name>
#
# Needs the test engine in Alloy Test's Runtimes folder, and no Wine running. Logs, the shader cache and downloads
# aren't copied. To remove the copy, delete ~/Library/Application Support/Alloy Test.
set -euo pipefail
[ $# -eq 1 ] || { sed -n 2,10p "$0"; exit 2; }
support="$HOME/Library/Application Support"
src="$support/Alloy" dst="$support/Alloy Test" engine="$1"
[ -f "$src/library.json" ] || { echo "No Alloy library in $src" >&2; exit 2; }
[ -x "$dst/Runtimes/$engine/wine/bin/wine" ] || { echo "No test engine in $dst/Runtimes/$engine" >&2; exit 2; }
for f in library.json Prefixes Artwork D3DMetal; do
  [ ! -e "$dst/$f" ] || { echo "$dst already has $f: remove it first" >&2; exit 1; }
done
# An environment copied while Wine runs in it can have a half-written registry.
if pgrep -q -x wineserver; then echo "Wine is running: quit your games, and Steam, first" >&2; exit 1; fi
for d in Prefixes Artwork D3DMetal; do
  if [ -d "$src/$d" ]; then echo "[$(date +%T)] cloning $d"; cp -cpR "$src/$d" "$dst/$d"; fi
done
python3 -I - "$src" "$dst" "$engine" <<'PY'
import json, os, re, sys
src, dst, engine = sys.argv[1:4]
runtimes = os.path.join(src, "Runtimes")
engines = [n for n in sorted(os.listdir(runtimes)) if not n.startswith(".")] if os.path.isdir(runtimes) else []
names = "|".join(map(re.escape, engines)) or r"(?!)"

# Saved paths are plain (".../Application Support/Alloy/...") or file URLs (".../Application%20Support/Alloy/...").
def path(s):
    s = re.sub(r"(Application( |%20)Support/)Alloy(?=/|$)", lambda m: m.group(1) + "Alloy" + m.group(2) + "Test", s)
    return re.sub(r"(Application(?: |%20)Support/Alloy(?: |%20)Test/Runtimes/)(?:" + names + r")(?=/|$)",
                  lambda m: m.group(1) + engine, s)

def walk(v):
    if isinstance(v, str): return path(v)
    if isinstance(v, list): return [walk(x) for x in v]
    if isinstance(v, dict): return {path(k): walk(x) for k, x in v.items()}
    return v

for name in ["library.json", "prefixes.json", "settings.json", "game-scans.json", "game-feedback.json"]:
    f = os.path.join(src, name)
    if os.path.isfile(f):
        with open(f, encoding="utf-8") as i: data = walk(json.load(i))
        with open(os.path.join(dst, name), "w", encoding="utf-8") as o: json.dump(data, o, indent=2, ensure_ascii=False)
        print("copied", name)

# Registries: Z:\Users\...\Application Support\Alloy\... in any case, with "\\" (how a .reg file writes a backslash)
# or "/" between the parts.
sep = r"(?:\\\\|/)"
root = re.compile(r"(application support" + sep + r")(alloy)(?=" + sep + r'|")', re.I)
runtime = re.compile(r"(application support" + sep + "alloy test" + sep + "runtimes" + sep + r")(?:" + names + r")(?=" + sep + r'|")', re.I)
def test(m):
    word = m.group(2)
    return m.group(1) + word + (" TEST" if word.isupper() else " Test" if word[0].isupper() else " test")
prefixes = os.path.join(dst, "Prefixes")
for p in sorted(os.listdir(prefixes)) if os.path.isdir(prefixes) else []:
    for reg in ["system.reg", "user.reg", "userdef.reg"]:
        f = os.path.join(prefixes, p, reg)
        if not os.path.isfile(f): continue
        with open(f, encoding="latin-1", newline="") as i: text = i.read()
        new = runtime.sub(lambda m: m.group(1) + engine, root.sub(test, text))
        if new != text:
            with open(f, "w", encoding="latin-1", newline="") as o: o.write(new)
            print("pointed %s/%s at Alloy Test (%d paths)" % (p, reg, len(root.findall(text))))
PY
echo "[$(date +%T)] done: $dst"
