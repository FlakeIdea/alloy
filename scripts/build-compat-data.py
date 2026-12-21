#!/usr/bin/env python3
"""Builds Resources/compat/compat.json, the small table Alloy reads to say, before a game is started, what
anti-cheat it has and how it runs for players on Linux with Proton (which shares Wine with Alloy).

  scripts/build-compat-data.py <AreWeAntiCheatYet games.json> <ProtonDB reports_piiremoved.json> <out.json>

Sources and licences:
  - AreWeAntiCheatYet (github.com/AreWeAntiCheatYet/AreWeAntiCheatYet, games.json), MIT licence.
  - ProtonDB data exports (github.com/bdefore/protondb-data), Open Database License 1.0. The table made here is a
    database derived from it and is offered under the same licence; see Resources/compat/NOTICE.md.
Only counts are kept from ProtonDB: no report text, no system details. Run with python3 -I.
"""
import json, sys, time, collections

def main():
    # ProtonDB's export is optional ("-" leaves it out): its reports are from Linux, and Alloy's pages show only what
    # holds on a Mac, so the shipped table is built without it.
    awacy_path, pdb_path, out_path = sys.argv[1:4]
    games = json.load(open(awacy_path, encoding="utf-8"))
    anticheat = []
    for g in games:
        name = (g.get("name") or "").strip()
        status = g.get("status")
        if not name or status not in ("Supported", "Running", "Broken", "Denied", "Planned"):
            continue
        steam = str((g.get("storeIds") or {}).get("steam") or "").strip()
        entry = {"n": name, "st": status, "ac": [a for a in g.get("anticheats", []) if isinstance(a, str)]}
        if steam.isdigit():
            entry["s"] = int(steam)
        anticheat.append(entry)
    anticheat.sort(key=lambda e: e["n"].lower())

    proton = {}; newest = 0
    if pdb_path != "-":
        reports = json.load(open(pdb_path, encoding="utf-8"))
        newest = max(int(r.get("timestamp") or 0) for r in reports)
        since = newest - 2 * 365 * 86400            # the last two years: older reports describe older Proton
        total = collections.Counter(); works = collections.Counter(); title = {}
        for r in reports:
            if int(r.get("timestamp") or 0) < since:
                continue
            app = str(((r.get("app") or {}).get("steam") or {}).get("appId") or "")
            verdict = (r.get("responses") or {}).get("verdict")
            if not app.isdigit() or verdict not in ("yes", "no"):
                continue
            total[app] += 1
            title[app] = ((r.get("app") or {}).get("title") or "").strip()
            works[app] += verdict == "yes"
        # The title lets a game that wasn't added from Steam be found by its name.
        proton = {app: [n, works[app], title.get(app, "")] for app, n in sorted(total.items(), key=lambda kv: int(kv[0])) if n >= 5}
    out = {"version": 1,
           "protonThrough": time.strftime("%Y-%m-%d", time.gmtime(newest)) if newest else "",
           "proton": proton, "anticheat": anticheat}
    json.dump(out, open(out_path, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    print(f"{len(anticheat)} anti-cheat entries, {len(proton)} games with Proton reports, through {out['protonThrough']}")

main()
