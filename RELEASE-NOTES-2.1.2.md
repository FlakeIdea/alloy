# Alloy 2.1.2

Alloy now notices when a game wants DirectX 12, and diagnostics reports show how a game ran while you played.

## DirectX 12 games
- Some games need DirectX 12, which DXMT doesn't have. Before, Alloy said the game was running while it quietly failed or showed its own error. Now Alloy notices when a game asks for DirectX 12 and doesn't fall back to DirectX 11, and offers to switch it to D3DMetal. If this Mac doesn't have D3DMetal yet, it offers to add it from Apple's free Game Porting Toolkit.
- Alloy remembers the game, so the next time you press Play it asks first instead of starting a game that can't run.
- Games that only check for DirectX 12 and then use DirectX 11 aren't affected.
- Diagnostics explains it too, with the line from the log.

## How the game ran, in your reports
- While a game runs, Alloy notes every 30 seconds how it's doing: its frame rate while metrics are showing, its CPU and memory use, and whether your Mac is hot or in Low Power Mode. It also notes the moment anything changes sharply, such as "FPS fell from 60 to 14".
- Diagnostics reports list these notes under "During play", so a game that slows down after a while shows when it happened and what changed with it.
- The frame rate comes from Apple's Metal HUD, so it's only measured while metrics are showing. Nothing is sent unless you click Send, and Preview shows the whole report first.

## Also in this update (from 2.1.1)
- Some DirectX 11 games ran smoothly at first, then slowed down after about 30 seconds on Macs with a 60 Hz display. With the frame rate limit at the display's maximum, Alloy no longer adds its own limiter on top of the display's refresh, so frames don't pile up.

## Privacy
- The Terms & Privacy now say that reports include how the game ran. They're still version 5, so you won't be asked to accept them again.

## Get it
Check for Updates in Alloy, or [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-2.1.2.zip` · 4.6 MB · Apple silicon and Intel, macOS 14+
SHA-256 `d5e7451fea4904b5c7cefddb8348e5590d2256fe8261ce5119143adeda60e1ea`

297 tests pass. Free and open source under GPL-3.0.
