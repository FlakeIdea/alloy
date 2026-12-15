# Alloy 3.0

Alloy now has its own engine for DirectX 12 games: **Alloy Game Engine DirectX 1–12**. It runs DirectX 10, 11 and 12 games straight on Metal, with MetalFX upscaling and frame generation built in, and in our tests it's faster than CrossOver's D3DMetal.

## The new engine
- DirectX 12 games run on Alloy's own engine. D3DMetal is still there for games that need it (and for ray tracing).
- Games that use AMD FSR 3.1 get Apple MetalFX upscaling and frame generation in its place.
- Lower memory use in big DirectX 12 games, so the game doesn't run out of video memory and stutter.
- HDR: games' normal white matches your display's, Unreal Engine games find HDR at start, and HDR goes to the display directly.
- Fixes purple ground and water in Hogwarts Legacy.

Measured on a 14-inch MacBook Pro with M4 and 16 GB, full screen, against CrossOver 26 (D3DMetal), same settings:

| Game | Alloy 3.0 | CrossOver (D3DMetal) |
|---|---|---|
| Hogwarts Legacy, frame generation on (same save, same spot) | 132–133 fps | 88–90 fps |
| Hogwarts Legacy, frame generation off | 76–77 fps | 69–71 fps |
| Cyberpunk 2077 benchmark, FSR 3 + frame generation (2 runs) | 80.8 fps | 66.0 fps |
| Cyberpunk 2077 benchmark, Medium, no upscaling | 32.6 fps | 31.4 fps |

The native Mac version of Cyberpunk 2077 averaged 33.5 fps on the same Mac and settings, so Alloy runs the Windows game at 97% of native.

## Updates and the engine
- Alloy 3.0 runs games only on the new engine. Games don't start on the engine from Alloy 2.1.4 and older: Alloy asks you to install the new one (one click, 249 MB) and then moves your environments to it, with their games, saves and settings. Saves are backed up first.
- Alloy now updates itself. A newer version downloads in the background, is checked, and goes in place when you quit Alloy, or straight away with Restart Now. You can turn this off in Settings → Install updates automatically.

## Frame generation
- **Alloy Frame Generation** (Off, Smooth or Low delay) on each game's page adds frames in between the game's own. In games with AMD FSR 3.1 it uses the game's own motion data; you can pick who makes the frames, Alloy or Apple MetalFX.
- It stands by on its own when a game doesn't need it, and no longer switches on and off in fast menus.

## Game page
- Each game's page is a short list, one line per setting, with details when you want them.
- Upscaling, frame generation, DLSS → MetalFX and ray tracing are in the main Graphics panel.
- New **Video memory** setting: 6 GB on 16 GB Macs, 8 GB for large games, up to three quarters of your Mac's memory (with a warning above half).
- New **Keep game memory ready** setting (Automatic or Off), so the game's memory isn't swapped out mid-play.

## Fixes
- Steam left half closed after a game exits is now closed and opened fresh.
- Looking around with the mouse no longer stops at the edge of the screen.
- DirectX 12 games that ship NVIDIA Streamline or AMD FSR 3.1 files (Cyberpunk 2077) start again on D3DMetal.
- Compatibility mode and the engine's name are shown correctly on the game page and in Setup.

## Good to know
- Games that load DLSS through NVIDIA Streamline (Diablo IV, Cyberpunk 2077) only accept DLSS files signed by NVIDIA, so they can't offer DLSS on a Mac, with any version of Apple's Game Porting Toolkit. Use their FSR setting or Alloy Frame Generation.
- Ray tracing works on D3DMetal, not yet on Alloy's own engine.

## Get it
In Alloy 2.1.4, click **Update to 3.0** in the toolbar (or Check for Updates), or download it from [flake.co.in/alloy](https://flake.co.in/alloy). Alloy 3.0 then asks for the new engine, which it downloads with one click. From 3.0 on, updates install themselves.

`Alloy-3.0.zip` · 5.1 MB · Apple silicon and Intel, macOS 14+\
SHA-256 `c87cc85a81b0db678a68abdcde1adc72d5806e1d155901f9b2da366ea8adc3dd`

Engine `alloy-dxmt-dx12-3.0-cx26.3-2.tar.xz` · 249 MB\
SHA-256 `ddc24c5de78e7e6aea2e8e965c668638a932595793dbd77ed324dfb0556aa69d`

360 tests pass. Free and open source under GPL-3.0.
