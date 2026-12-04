# Alloy 2.1.3

Games built on Chromium, such as RPG Maker MV and MZ games, now show their picture.

## Games that stayed see-through
- Some games started, played their music and took input, but their window showed only the title bar with nothing behind it, and full screen was blank. These games are built on Chromium (NW.js, which RPG Maker MV and MZ use, or Electron), which draws from a separate helper process that a Mac can't show in the game's window.
- Alloy now recognises these games by their files and starts them so they draw in the game's own process, still on the graphics chip.
- If a game like this still shows an empty window, Diagnostics explains it and says which launch argument to add.

## Get it
Check for Updates in Alloy, or [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-2.1.3.zip` · 4.6 MB · Apple silicon and Intel, macOS 14+
SHA-256 `1f04c027bdfa2415ca3345585003acbf2c45a58f11f2c20a3340ec3f330a6a0f`

302 tests pass. Free and open source under GPL-3.0.
