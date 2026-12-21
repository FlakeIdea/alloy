# Compatibility data in Alloy

`compat.json` is built by `scripts/build-compat-data.py`. Alloy reads it on the Mac; it never sends the names of
your games anywhere to look them up.

- **AreWeAntiCheatYet** (areweanticheatyet.com, github.com/AreWeAntiCheatYet/AreWeAntiCheatYet): which anti-cheat
  a game uses and whether it lets the game run through Wine. MIT licence, Copyright (c) the AreWeAntiCheatYet
  contributors. Alloy reads each verdict for a Mac: support that exists only on Linux is shown as not working.

The script can also add counts from ProtonDB's data exports (github.com/bdefore/protondb-data, Open Database
License 1.0). They describe Linux, so the table shipped with Alloy is built without them.
