# Alloy 3.0.1

DirectX 10 and 11 games now go straight to your display instead of being composited, and the Metal HUD no longer disappears.

## Direct instead of Composited
- Most Unreal Engine games (Hello Neighbor, for one) draw a 10-bit picture. On DirectX 10 and 11, Alloy's engine handed it to macOS in a format macOS always composites, which costs extra GPU work every frame. Apple's HUD said "Composited".
- Engine 3.0.1 hands over the same 10 bits in the order macOS shows directly. The HUD now says "Direct". DirectX 12 games already had this fix.
- While Alloy Frame Generation is adding frames, its picture sits over the game's, so macOS composites the two. Whenever it isn't adding frames, the game is shown Direct.

## The Metal HUD stays
- When frame generation stepped in for a moment (a level loading, say) and then stepped back, the HUD went away for the rest of the game. It now comes back.

## Tested
Hello Neighbor (DirectX 11) on a 14-inch MacBook Pro with M4, full screen, 120 Hz. Before: Composited at the title screen and in the level, and the HUD gone after the first level loaded. After: Direct in both, read from macOS inside the game and from Apple's HUD, and the HUD stayed after loading. The new `d3d11.dll` differs from engine -2's only by this fix: rebuilt without it, it matches the shipped file apart from its timestamp.

## Get it
Alloy 3.0 installs this update by itself when you quit it (or click **Restart Now**). The next time you press Play, Alloy offers engine 3.0.1 (248 MB) and moves your games to it, with their saves and settings. Or download Alloy from [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-3.0.1.zip` · 5.1 MB · Apple silicon and Intel, macOS 14+\
SHA-256 `e08fd111d78e8d5441357bcfa99afd522909ec49dffad36b74911b581dec3886`

Engine `alloy-dxmt-dx12-3.0.1-cx26.3-1.tar.xz` · 248 MB\
SHA-256 `ca3040987fbee224fc32a6ac15e51b3e2fc1d667860ac7fb91c1c805fb4c48ec`

360 tests pass. Free and open source under GPL-3.0.
