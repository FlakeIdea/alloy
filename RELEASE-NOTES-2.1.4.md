# Alloy 2.1.4

Games built on Chromium (NW.js, which RPG Maker MV and MZ use, and Electron) now work from the oldest versions to the newest.

## Older games: black window, or closing after a few seconds
- Games on older Chromium (NW.js 0.27 and older, Electron 2 and older) try to show their picture through a part of Windows that Wine doesn't have. Their window stayed black or white, and some closed themselves after about ten seconds.
- Alloy now reads which Chromium a game uses and starts these older ones with `--disable-direct-composition`, so they draw normally. Newer versions don't get it, because there it would change the colours.

## New Electron games: stopping at start
- New Electron games (Electron 45) stopped right at start, or froze the first time they wrote to their log, because of how Alloy collected their output.
- Alloy now collects NW.js and Electron games' output through files, and still knows when the game closes.

## Tested
On engine -11 (DXMT), started through Alloy and checked on screen: NW.js 0.23, 0.27, 0.29, 0.33, 0.55 and 0.121 (the newest), and Electron 2, 38 and 45 (the newest). All drew correctly at 59 to 119 FPS, on the graphics chip. Not tested: Dujanah itself, and games started with the Play button inside Steam's own window, which don't get these fixes.

## Get it
Check for Updates in Alloy, or [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-2.1.4.zip` · 4.6 MB · Apple silicon and Intel, macOS 14+
SHA-256 `11a34918ab646756fb4405598b6491c40ce8708aaeefc8c026e04b24e1af6f3a`

310 tests pass. Free and open source under GPL-3.0.
