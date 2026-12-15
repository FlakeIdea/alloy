# Compatibility matrix

## Graphics paths

| Backend | DirectX | Needs | Licence | Status in Alloy |
|---|---|---|---|---|
| WineD3D (OpenGL) | 1–11 | Any Wine | LGPL | Offered always. Slowest; OpenGL is deprecated on macOS |
| WineD3D (Vulkan) | 1–11 | Wine + MoltenVK | LGPL / Apache-2.0 | Experimental |
| Wine vkd3d | 12 | Wine + MoltenVK | LGPL | Experimental, low compatibility |
| DXVK-macOS 1.10.x | 10–11 | Wine + MoltenVK + DLLs installed in the prefix | zlib | Experimental. Upstream DXVK 2.x/3.x does not run on MoltenVK |
| vkd3d-proton | 12 | Vulkan features MoltenVK lacks | LGPL | **Not offered**: not viable on macOS |
| D3DMetal | 11–12 | GPTK-based Wine + D3DMetal.framework, supplied by you | Proprietary (Apple) | Offered when detected; never bundled |

## Game test log

A game is listed as working only after an actual test. Every entry records the game version,
runtime, graphics path, preset, resolution, measured FPS (average / 1% low), artefacts and stability.

| Game | Version | Runtime | Graphics | Preset / resolution | Avg / 1% low | Result | Date |
|---|---|---|---|---|---|---|---|
| Wine built-in `cmd.exe` (x64 console) | Wine 11.20 | Wine Devel 11.20 (Gcenx, x86_64 via Rosetta 2) | WineD3D (OpenGL), not exercised (console program) | — | — | **Works**: launched through Alloy, output captured, exit codes 0 and 7 reported correctly | 2026-10-29 |
| Unigine Heaven 4.0 (32-bit, DX11) | Wine 11.20 | Wine Devel 11.20 (Gcenx) | WineD3D (OpenGL), confirmed by Wine log | — | — | **Fails to render DX11**: Heaven reports “feature level 10.0 is not supported”; benchmark never completed (stopped at 420 s). Installer needed innoextract (Inno Setup crashes under WoW64). 32-bit, so cannot use D3DMetal | 2026-10-30 |
| Unigine Superposition 1.1 (64-bit, DX11), fullscreen requested 1080p, actual 1920×1200, High (shaders/textures High, DoF + motion blur on) | Wine 7.7 | Game Porting Toolkit 3.0-3 (Gcenx), bundled D3DMetal 3.0 | D3DMetal, confirmed by log | — | — | **Works**: avg 32.9 FPS (min 28.2, max 40.2); with ROSETTA_ADVERTISE_AVX avg 32.6 (no gain). Superposition reports only min/avg/max, no 1% lows. Base M4, 10-core GPU | 2026-10-31 |
| Unigine Superposition 1.1, 1080p fullscreen, shaders/textures Medium, DoF/motion blur off | Wine 7.7 | GPTK 3.0-3, D3DMetal 3.0 | D3DMetal, confirmed | — | — | **Works**: avg 55.1 FPS (min 44.9, max 70.7) | 2026-10-31 |
| Unigine Superposition 1.1, 1080p | Wine 7.7 | GPTK 3.0-3 base + Apple D3DMetal 4.0 beta 3 redist | D3DMetal requested | — | — | **Fails**: dxgi.dll does not load, game falls back to OpenGL. Alloy now refuses to build this combination | 2026-10-31 |
| Unigine Superposition 1.1, 1080p | Wine 11.20 | Wine Devel (Gcenx) | WineD3D OpenGL, confirmed | — | — | **Fails**: “feature level 11.0 is not supported” | 2026-10-31 |
| Unigine Superposition 1.1, 1080p | Wine 11.20 | Wine Devel (Gcenx) + MoltenVK | WineD3D Vulkan, confirmed | — | — | **Fails**: hangs at startup (MoltenVK: no buffer robustness) | 2026-10-31 |
| Unigine Superposition 1.1, fullscreen, High | Wine 11.0 (CrossOver 26.3 sources, built locally) | Alloy · DXMT 0.80 | DXMT requested; not confirmed by log (DXMT printed no info lines in fullscreen runs) | — | — | **Works**: at 1920×1200 (fullscreen picked the display's 16:10 mode) avg 35.7 FPS (min 9.8, max 43.3) and, warm shader cache, static wallpaper, on battery, avg 34.7 (min 28.7, max 42.1). An earlier 38.3 FPS run is excluded: it ran at 1800×1169. Same resolution as the D3DMetal 3.0 rows, so DXMT is ~7% faster on average here | 2026-10-31 |
| Unigine Superposition 1.1, 1080p | Wine 11.20 (upstream, Gcenx) | DXMT 0.80 | DXMT | — | — | **Fails**: “Failed to create metal view”: upstream winemac.drv does not export macdrv_functions | 2026-10-31 |
| Unigine Superposition 1.1, 1080p | Wine 11.20 (upstream, Gcenx) | D3DMetal 4.0 beta 3 | D3DMetal | — | — | **Fails**: page fault on start-up (needs CrossOver's winemac D3DMetal hooks) | 2026-10-31 |
| Unigine Superposition 1.1, fullscreen 1920×1200, High | Wine 11.0 (CrossOver 26.3 sources, built locally) | Alloy · D3DMetal 4.0 beta 3 | D3DMetal, confirmed by log | — | — | **Works**: avg 32.7 FPS (min 27.6, max 40.3), on battery. Same as D3DMetal 3.0 within noise; DXMT ~7% faster on this DX11 test. A first run at 1800×1169 (avg 35.2) is excluded as not comparable | 2026-10-31 |

### Alloy vs CrossOver 26.3, same benchmark (2026-10-31)

Unigine Superposition 1.1, DX11, fullscreen 1800×1169 (the Mac's desktop size; every layer lists it), High preset
(shaders/textures High, DoF + motion blur on), vsync off. Base M4 MacBook Pro, 10-core GPU, on the charger. Both apps
use Wine built from CrossOver 26.3 sources. CrossOver ran in a separate bottle created for the test. Runs were interleaved
between the apps. The active layer was confirmed by the libraries loaded in the Wine process (`winemetal.so` for DXMT,
`D3DMetal.framework` for D3DMetal). Superposition reports min/avg/max only, no 1% lows.

| App and path | Runs (avg FPS) | Mean avg | Min | Max |
|---|---|---|---|---|
| Alloy, DXMT main 3b25259 (dev build), MSync + AVX | 38.5, 38.1 | **38.3** | 32.7 | 46.3 |
| Alloy, DXMT 0.80, MSync + AVX | 38.0, 38.5 | **38.3** | 32.7 | 47.6 |
| CrossOver 26.3, DXMT (its July 2026 build), MSync | 37.7, 37.4 | 37.6 | 31.7 | 45.1 |
| Alloy, D3DMetal 4.0 beta 3, MSync + AVX | 35.9, 35.4 | 35.7 | 30.4 | 43.8 |
| CrossOver 26.3, D3DMetal 3.0, MSync | 35.9, 35.3 | 35.6 | 29.8 | 44.3 |
| CrossOver 26.3, Auto (its default) | no complete run at 1800×1169 | — | — | — |

- Alloy's DXMT paths beat CrossOver's best path (DXMT) in all four pairings, by about 2% on average.
- CrossOver's Auto mode stopped early in every attempt at 1800×1169. Its one complete run (1920×1200) scored 33.0, the
  same as D3DMetal 3.0 at that resolution (32.9), so Auto most likely uses D3DMetal 3.0 for this benchmark. That is about
  7% below Alloy's DXMT path at equal resolution.
- Many runs in both apps ended with Superposition's own "Benchmark stopped" (it stops on input or focus change); only
  complete runs are listed.

### Superposition rerun on engine -7 (2026-11-16)

Same benchmark and settings as above (1800×1169 confirmed in Superposition's log), engine `dxmt-0.80-cx26.3-7`,
Alloy's defaults (MSync), on the charger, low input delay on and off alternating. CrossOver is no longer installed on
the test Mac, so it was not rerun.

| Alloy setting | Runs (avg FPS) | Mean | Min | Max |
|---|---|---|---|---|
| Low input delay on (then the default, 1 frame queued) | 37.6, 38.0 | **37.8** | 32.2 | 46.6 |
| Low input delay off (3 frames queued) | 35.9 | 35.9 | 30.9 | 43.5 |

The same as on 2026-10-31 (38.3) within run-to-run spread: this test is GPU-bound, and the engine changes since then
(32-bit math, registry saves, frame queue) don't touch it. Low input delay costs no frame rate here. Of ten runs, seven
ended within about 20 s of starting with Superposition's "Benchmark stopped" (it stops on input or focus change) and
are excluded; the cause was not found. Published on flake.co.in/alloy/benchmarks/.

**Why the 3-frame run scored lower: heat, not the setting.** A D3D11 test program (`qtest.exe`: a pixel shader with
about 26 ms of GPU work per frame, optionally 12 ms of busy CPU work per frame, no vsync, 8 s per run after a 2 s
warm-up) alternated `dxgi.maxFrameLatency=1` and the default five times each on engine -7:

| Case | 1 frame (fps) | Default, 3 frames (fps) |
|---|---|---|
| GPU only | 38.55, 38.53, 38.12, 37.14, 36.23 (mean 37.71) | 38.86, 38.66, 37.36, 36.70, 36.12 (mean 37.54) |
| 12 ms CPU + 21 ms GPU | 47.86, 47.92, 46.08, 45.11, 44.66 (mean 46.33) | 48.49, 47.38, 45.62, 45.23, 45.20 (mean 46.38) |
| GPU only, after 3 min idle | 38.51 | 38.75 |

Each pair is within about 1% and the winner alternates; both fall about 6% over four minutes of load and recover
after a rest (`pmset -g therm` recorded no warning). The 35.9 Superposition run started straight after a full run;
the 38.0 one followed a cool-down. Nothing changed in the engine. Future benchmark rounds should rest between runs
and alternate the order. The later test below found a cost of 1 frame that shows only while the Mac is cool.

### Alloy vs Highball, and frames prepared ahead (2026-11-16)

Highball 0.10.26 (`/Applications/Highball.app`), default engine `x64-sikarugir10.0_6-r28` (Wine 10.0, Highball's own
DXMT build), run with the environment from its launch log (its renderer folders in `WINEDLLPATH_PREPEND`, MSync on,
AVX not advertised, `WINEDEBUG=-all`) in a test bottle, against engine -8 (`qtest.exe`, 1600×1000 window, apps
alternating in pairs):

| Case | Alloy (fps) | Highball (fps) |
|---|---|---|
| GPU only, Alloy 1 frame | 38.59, 36.89, 36.43, 36.15 | 38.95, 38.89, 36.34, 36.17 |
| 12 ms CPU + 21 ms GPU, Alloy 1 frame | 47.94, 43.88, 44.62, 44.55 | 48.70, 45.95, 45.21, 45.26 |
| Same, Mac cool: Alloy 1 / 2 / game's own | 48.53 / 49.38 / 49.06 | 49.38 |
| Same, Mac cool, two rounds: Alloy 1 / game's own | 48.50 / 49.27, 48.45 / 49.24 | 49.38, 49.35 |

Highball doesn't limit the frame queue, so its games queue 3. Alloy's lag was the 1-frame queue alone: at 2 frames
the two are equal. An instrumented DXMT d3d11 (Metal command buffer GPU start/end times, frame-latency wait,
`nextDrawable` wait) showed why: with 1 frame the next command buffer is committed about 8.8 ms before the GPU needs
it, the GPU is never idle between frames, and `nextDrawable` takes 0.03 ms; but the GPU takes 20.89 ms per frame
against 20.63 ms with 2 frames waiting, about 1.3% longer for the same work. Nothing in DXMT waits needlessly; the GPU
itself runs slower with a shallower queue. Delay (`qtestd.exe`, the same test timing a D3D11 event query from the
start of each frame's CPU work), GPU-heavy frames at about 38.5 fps: 52.5 ms with 1 frame, 77.6 ms with 2, 104.5 ms
with 3.

So from Alloy 1.0.1 each game has a choice (`FrameQueue`): Standard, 2 frames (the default), Low input delay, 1 frame,
or the game's own. Games saved with the old setting on (the old default) get Standard, with it off the game's own.

Superposition, one complete run each, different hours: Alloy 37.8 (1 frame), Highball 37.8. A full series couldn't be
run: Superposition stops when its window isn't active, and on macOS 14 and later a program started from a shell or a
helper app (`open`, `NSRunningApplication.activate`) can't take focus from the app in front.

### Expectations, not results

* Both games are Unreal Engine titles that default to DX12, with a `-dx11` fallback.
* With free components only (WineD3D or DXVK-macOS), expect poor performance or rendering problems.
  A D3DMetal-capable runtime is the realistic path to good quality at 60 FPS on an M4.
* 16 GB of unified memory is shared between CPU and GPU. Measure memory pressure before raising
  texture settings to their maximum.

## DLSS → MetalFX (added 2026-10-31)

Games that support NVIDIA DLSS can use Apple MetalFX instead, as CrossOver's game bottles do
(`D3DM_ENABLE_METALFX=1` / `DXMT_ENABLE_NVEXT=1` plus the NGXCore registry path):

| Layer | DLSS upscaling | DLSS Frame Generation |
|---|---|---|
| DXMT (DX10/11) | MetalFX temporal scaler via DXMT's `nvngx.dll` | Not available |
| D3DMetal 4 (DX11/12) | MetalFX via `nvngx-on-metalfx` | MetalFX frame interpolation (in D3DMetal 4's code; not documented by Apple) |

* Verified: the shims are installed, the registry entry is written and read back by Wine's
  `reg.exe`, and the switch variables are set. **Not yet measured in a game.**
* Alloy turns it on automatically for games that ship `nvngx_dlss.dll`. DLSS still has to be
  enabled in the game's own graphics settings.

### Frame generation (added 2026-11-04)

Frame generation is offered only where the game supplies its own depth and motion vectors. Without them,
made-up frames smear moving edges and the HUD and add input delay, so Alloy doesn't generate frames for other games.

* **DLSS Frame Generation** (`nvngx_dlssg.dll`, DirectX 12, 64-bit): new games go to D3DMetal 4 with DLSS on and
  without `-dx11`; existing games get a "Frame generation available" offer with Not now. D3DMetal 4 runs it as MetalFX
  frame interpolation from the game's data. Needs a D3DMetal build with `MTLFXFrameInterpolator` (Alloy checks).
* **AMD FidelityFX** (`amd_fidelityfx_*.dll`, `ffx_fsr3*`, `ffx_frameinterpolation*`): FSR Frame Generation runs in
  the game's own shaders, so the game page points to the game's setting.
* Every game page has a Frame generation line saying which case applies.
* **Not yet tested in a game**: no game with DLSS Frame Generation was available on the test Mac.

## MetalFX upscaling for games without DLSS (added 2026-11-01)

On DXMT, the game page's **MetalFX upscaling** picker (Off, 1.5×, 2×, 3×; CLI `--metalfx <factor>`)
turns on DXMT's MetalFX swapchain (`DXMT_METALFX_SPATIAL_SWAPCHAIN=1`,
`d3d11.metalSpatialUpscaleFactor` in `DXMT_CONFIG`). Every finished frame passes through Apple's
MetalFX spatial scaler and reaches the display at factor × the game's resolution. The game itself
still renders at its own resolution. Off by default.

Measured on this M4 (DXMT 0.80, battery power, a D3D11 test with a GPU-bound pixel shader, a
borderless 1800×1169 window, no frame cap; two interleaved rounds that matched to within 1 FPS):

| Game resolution | MetalFX | Output | FPS |
|---|---|---|---|
| 1800×1169 | Off | 1800×1169 | 91.3 |
| 1800×1169 | 2× | 3600×2338 | 77.7 |
| 1200×778 | 3× | 3600×2334 | 137.1 |
| 1200×778 | 1.5× | 1800×1167 | 172.5 |
| 1200×778 | Off | 1200×778 | 197.9 |

* Evidence that it is in use: Apple's Metal HUD shows a MetalFX section ("Scaling Spatial",
  input 1800×1169, target 3600×2338) and a 3600×2338 drawable.
* It costs about 2 ms of GPU time per frame at full Retina size. FPS rises only when the
  in-game resolution is lowered.
* On the test's hard-edged checkerboard, MetalFX's sharpening leaves light halos at the corners.
  **Not yet compared in a game.**
* Don't combine it with a game's DLSS → MetalFX. That would upscale twice.
* If DXMT reports "MetalFX spatial scaler is not supported on this device", Alloy shows a
  warning finding.

## Environment setup fixes (2026-10-31)

* The self-built runtimes have no Wine Mono or Gecko. `wineboot --init` used to stop at the
  Mono download prompt. Wine sets up 32-bit support after that step, so environments created
  before this fix have an empty `syswow64` and cannot run 32-bit programs (installers, launchers).
  Recreate them, or use **Switch to DXMT** on the game page, which makes a new one.
* Steam installs into its own environment from the Library ("Install Steam"). It needs a network
  that does not block Steam or intercept HTTPS.

## Steam client (fixed 2026-11-01)

Two runtime gaps stopped Steam, both fixed by `scripts/patch-wine-runtime.sh` (see DEPENDENCIES.md):

| Symptom | Cause | Fix |
|---|---|---|
| Sign-in window black (white with GPU on) | Chromium's GPU process draws into the browser's window from another process; the macOS driver cannot show that | kernelbase starts `steamwebhelper.exe` with `--no-sandbox --in-process-gpu --disable-gpu`, as Proton does and as CrossOver's Steam bottle shows in its logs |
| "Crypto API failed certificate check, error flags 0x00000008", QR code greyed out, `LogonFailure No Connection` | Runtimes were built `--without-gnutls`, so bcrypt cannot verify signatures and schannel has no TLS | GnuTLS 3.8.3 (with gmp and nettle) built from the same source release; bcrypt and secur32 rebuilt against it |

* Verified on DXMT 0.80 (Steam client 1792618285): the sign-in window draws, the client connects
  to a Steam server over WebSocket and shows a live sign-in QR code. **Signing in and running a game
  from Steam are not yet tested.**
* All four Alloy runtimes are patched. `alloyctl runtimes` shows "GnuTLS" and "Steam web helper
  fix" for each. Install Steam picks a runtime that has both, and Diagnostics warns when Steam runs on
  one that lacks them.
* GnuTLS also gives every other Windows program working HTTPS through Windows' own APIs (WinHTTP,
  WinINet), which online features and launchers use.

## Game stores and online play (2026-11-01)

**Setup → Game stores** installs each store's official app into its own environment: Steam, Epic Games Launcher,
EA app, Ubisoft Connect, GOG Galaxy and Battle.net. Downloads come only from each store's own hosts over HTTPS;
a redirect elsewhere is refused.

| Store | Installer | Engine support | Tested |
|---|---|---|---|
| Steam | Silent (`/S`) | Steam web helper fix and GnuTLS (Alloy patches) | Sign-in window and QR code (on an unfiltered network); signing in **untested** |
| Epic Games Launcher | `msiexec /i … /qb`; starts with `-SkipBuildPatchPrereq` | CrossOver's own kernelbase fix for `EpicGamesLauncher.exe` is in the engine | **Untested** (not downloaded, as asked) |
| Ubisoft Connect | Silent (`/S`) | CrossOver's fix for `upc.exe` and `UplayWebCore.exe` is in the engine | **Untested** |
| Battle.net | Its own windows | CrossOver's Battle.net registry fix is in advapi32 | **Untested** |
| EA app, GOG Galaxy | Their own windows | GnuTLS only | **Untested**. GOG's web installer can hang under Wine Mono (WineHQ bug 49132); GOG games also come as offline installers |

* Games installed in Steam (`steamapps/appmanifest_*.acf`, fully installed only) and the Epic Games Launcher
  (`ProgramData/Epic/EpicGamesLauncher/Data/Manifests/*.item`) are added to the library on start and whenever the
  store app closes. They start through the store (`steam://rungameid/<id>`,
  `com.epicgames.launcher://apps/<namespace>%3A<item>%3A<app>?action=launch&silent=true`), which signs them in.
* **Sign-in failures on filtered networks.** On 2026-11-01 Steam showed "Download failed: http error 0" and its
  connectivity test got HTTP 403. The network's FortiGuard filter ("Web Filter Violation") answered for
  `steamconnecttest.com` and reset HTTPS to Steam, Epic accounts, EA, Ubisoft, GOG and Battle.net, for macOS
  itself as well. Alloy now checks each store's sign-in server from macOS (Setup, `alloyctl check-stores`,
  and whenever a store app starts) and says when a network blocks it. It does not get around filters.
* **Networking inside Wine works**, measured with a test program in the Steam environment: DNS, TCP, UDP (a raw
  DNS query to 1.1.1.1) and WinHTTP HTTPS with certificate checks (Google, Cloudflare: HTTP 200). Steam and Epic
  failed there only with error 12157, the same block.
* Anti-cheat: the game page names Easy Anti-Cheat, BattlEye or Riot Vanguard found in a game's folder before its
  first start, as well as in its log. Online modes behind them may refuse Wine on a Mac.
* The app declares `NSLocalNetworkUsageDescription`, so macOS can ask before games find players on the local network.

## Performance metrics (2026-11-01)

Metrics are Apple's Metal performance HUD. Every game loads it (`MTL_HUD_ENABLED=1`), and Alloy hides it in each
process as it appears: it watches the log for libMTLHud's first line (`exe[pid:tid] [libMTLHud] …`) and posts
`com.apple.metal.hud.notify.ToggleEnabled`, the notification behind the HUD's own ⇧F9 menu item. ⌥⌘M, a Carbon hot key
registered only while a game runs, posts the same notification. It needs no Accessibility permission. Verified on
macOS 27.2 with a Metal test app: the HUD hides and shows on the notification, including when it is posted right as the
HUD loads. **Show metrics when the game starts** (game page) skips the hiding; Settings can turn the shortcut off, and then
the HUD is not loaded at all.

## Visual C++ runtime (added 2026-11-01)

Games that need Microsoft's Visual C++ 2015–2022 runtime say so before they start (some Unreal Engine 5 games ask for
"Visual C++ for x64"). Wine's own msvcp140 is not enough for those checks.

* **Install Visual C++…** on the game page (or in the environment's menu) downloads `VC_redist.x64.exe` and
  `VC_redist.x86.exe` from Microsoft (aka.ms → download.visualstudio.microsoft.com, about 40 MB together), keeps them only
  if their SHA-256 matches the one in Microsoft's download address, and runs them with `/install /quiet /norestart`.
  Wine is then told to prefer Microsoft's DLLs (`native,builtin`, the list winetricks' `vcrun2022` uses).
* The installers are 32-bit programs, so the environment needs 32-bit support (every environment made since
  2026-10-31 has it).
* Diagnostics warns when a game ships Microsoft's installer (`_CommonRedist/vcredist`, Unreal's prerequisites) and its
  environment does not have the runtime.
* Verified in a new DXMT environment: both installers finished in about a minute, the registry reports
  v14.44.35211.00 for x64 and x86, and a test program loads Microsoft's msvcp140, vcruntime140 and vcruntime140_1
  (14.44.35211), not Wine's. **Not yet tested with a game that requires it.**
* Fixed the same day: Wine writes "installed" Visual C++ 14.42 registry keys into every new environment, so Alloy
  reported the runtime as installed when only Wine's stand-in DLLs were there (and hid the Install button). Detection
  now requires Microsoft's msvcp140/vcruntime140 DLLs in system32 and syswow64 (Wine's carry a "Wine builtin DLL"
  marker). Also verified in an existing environment: the test program there loads Microsoft's 14.44 DLLs.

## Videos, frame pacing and Game Mode (added 2026-11-01)

Measured with Alloy's own test programs (`test.mp4`: H.264 High 1280×720, 90 frames, AAC audio; a D3D11 pacing
test), not with the games.

* **Videos (MP4/H.264/AAC).** Unreal Engine menus that play a video background stayed blank, and one game's log showed
  Media Foundation's MP4 reader `{317df618-…}` as "not registered": the runtimes had no GStreamer. They now include
  GStreamer 1.24 with Apple's VideoToolbox/AudioToolbox decoders (no software H.264 decoder is bundled). Existing
  environments get the decoder registered on their next launch. Result: all 90 frames and the audio decode, in 64-bit
  and 32-bit programs, in a new environment and in two existing ones.
* **Frame-rate cap.** Rendering faster than the display presents unevenly: uncapped, the pacing test ran at 240 FPS
  with half its frames over 1.5× the average frame time. **Frame rate cap** on the game page now defaults to the
  display maximum (120 on ProMotion), through DXMT's `d3d11.preferredMaxFrameRate`, DXVK's `DXVK_FRAME_RATE` or, for
  fixed values, D3DMetal's `D3DM_MAX_FPS` (its limiter paces 120 unevenly, so at the display maximum vsync limits
  it). Capped: 120.1 FPS, 2 of 840 frames over 1.5×.
* **ProMotion and exclusive fullscreen.** A game asking for 60 Hz exclusive fullscreen made Wine switch the display to
  60 Hz, which held one game to 60 FPS even with its limit on Unlimited. `patches/wine/0002` keeps the display at its
  fastest mode for the requested size. Result: the display stays at 120 Hz; with vsync off the test runs at 120.
* **Game Mode.** macOS turns Game Mode on only for apps in the games category, read from an app bundle's Info.plist;
  Wine's loader has none (macOS ignores the plist embedded in it). `patches/wine/0003` starts each Windows program from
  a small `<name>.exe.app` bundle in the games category, in the temporary folder CrossOver already uses for its
  per-program loader links. Result: macOS grants the program Game Mode in fullscreen ("game mode session" in
  `gamepolicyd`'s log). Wine's own programs in system32 are not marked as games.
* **A game froze after its intro.** With videos working, an Unreal Engine 4 game played its intro and then froze with the cursor
  still moving. Alloy's thread backtraces showed the game's main thread waiting on Media Foundation and Wine's
  media source waiting for an audio buffer that never came. Its main menu background video is
  unlike its MP4s: 3440×1440 H.264 at 57 Mbit/s with 16-bit PCM audio stored in half-second chunks, so about
  3.5 MB of video sits between two audio chunks. Wine keeps one buffer per stream and the demuxer's queue holds
  2 MB, and the media source waited for every stream's samples on one queue, so the audio wait held up the video
  requests that would have emptied the queue. `patches/wine/0004` waits for each stream on its own queue. Result,
  with a test clip of the same format and layout: before, Wine's Media Session froze after 1 video frame and 3
  audio buffers; after, all 600 frames and 10 s of audio play in real time, in 64-bit and 32-bit, and also when
  restarted from the start three times (as a looping menu does) and when closed mid-playback. The Source Reader
  decodes the clip fully. Seeking to a new position while playing still stops playback, as it did before the
  change. In the game (reported by the tester): it now reaches its main menu.
* **Unreal Engine 5 videos.** Unreal Engine 5 games play MP4s with Unreal Engine 5's Electra player, which
  hands Wine's H.264 decoder a Direct3D 11 device and asks for NV12 frames in textures. DXMT 0.80 cannot create NV12
  textures (nor does DXMT main), so the decoder failed on the first frame: a test program set up the same way decoded
  0 of 48 frames. CrossOver's Wine also hides NV12 from the decoder's list on macOS. `patches/wine/0005` declines a
  device without NV12 textures, so the caller decodes to system memory, and lists NV12 last instead of not at all.
  Result: 48 of 48 frames, correct pixels, with and without the device; the earlier Media Session and Source Reader
  tests (64- and 32-bit, the clip format above) still pass. Menu backgrounds in Bink 2 (`.bk2`) use a different
  player that this does not touch and that cannot be tested without RAD's tools. DXMT 0.80 also lacks
  `EnumAdapterByLuid` (DXMT main has it), which some Unreal Engine 5 games call at start-up. **Not yet checked in the game.**
* **Distant fog cut off in an Unreal Engine 4 game** (reported; open). The cause is not found yet. The game writes no
  log, and DXMT's log for it shows no errors. DXMT 0.80 passes a D3D11 test of the features Unreal Engine 4 draws fog
  with, compared against CPU results:
  * a 160×90×128 half-float volume filled and integrated by compute shaders, then sampled past its last slice;
  * layered rendering into every slice of a 3D texture through a geometry shader;
  * reversed-Z depth read through D32_FLOAT_S8X24 and D24_UNORM_S8 views, turned into exponential height fog from
    10 to 10¹³ units, with start and cutoff distances.

  DXMT does not support the depth-bounds test, so Unreal Engine does not use it.

## Shader stutter, start time and CPU scheduling (measured 2026-11-04)

Test Mac: M4 MacBook Pro, DXMT 0.80 engine. Programs written for these tests; no game was run.

**Shader caches.** DXMT saves converted shaders in an SQLite file and Metal saves the pipelines it builds from them,
both in macOS's cache folder (`getconf DARWIN_USER_CACHE_DIR`) under `dxmt/<program name>/`, which macOS may clear.
Alloy now keeps both in `ShaderCache/<game-id>/` in its support folder (`DXMT_SHADER_CACHE_PATH`, and a link for
Metal's `com.apple.metal`), carrying over what was already saved. A D3D11 program drawing with 200 different pixel
shaders, 20 frames:

| Caches | Worst frame | All 20 frames |
|---|---|---|
| None (first play) | 47–69 ms | 286–293 ms |
| Both kept | 11–21 ms | 124–175 ms |
| Only DXMT's file missing | 24–28 ms | 172–186 ms |
| Only Metal's cache missing | 31–37 ms | 249–257 ms |
| macOS cache folder cleared, Alloy's kept (3 runs) | 11–15 ms | 152–157 ms |

The first play of a game still converts every shader once; the saved work removes that from later plays.
DXMT reads at most 260 characters of the path, so very long support-folder paths fall back to DXMT's default.

**Start time.** Wine reaches a program's `main()` in 0.72 s, with or without its server already running and with or
without `winemenubuilder`. Keeping wineserver alive was not added. Alloy's own scan of a game's files (DirectX, DLSS,
Visual C++) took about 0.5 s for Steam's folder in a release build and ran on every visit to the game page; it is
now saved per program version in `game-scans.json`.

**CPU scheduling.** Running the game at a higher quality-of-service class did not reach the game (Wine re-executes
its loader, and an injected library never ran in the game process). With 10 busy background loops, frame times of a
4-thread test differed by less than 0.5 ms and the slowest frames were within noise. Not shipped; Game Mode already
gives the game priority.

**Crashes.** Wine's debugger window is turned off per environment (`ShowCrashDialog=0`), so a crashed game ends within
seconds with a backtrace in its log and Alloy's explanation, instead of waiting on Wine's dialog. Checked with test
programs that crash on a null pointer and on an illegal instruction.


## MSync (measured 2026-11-05)

All three engines (Alloy Game Engine, DXMT 0.80, D3DMetal 4.0b3) are built from CrossOver 26.3's Wine source, which
includes MSync (Mach-semaphore synchronisation). Alloy turns it on for every game unless the game's Sync setting says
otherwise. A test program (`synctest.exe`: two threads passing an event back and forth 20,000 times, then four threads
contending for one mutex for 1 s), two rounds each on the Alloy Game Engine:

| | Event round trip | Mutex locks per second |
|---|---|---|
| MSync on | 3.7–6.9 µs | 3.1 million |
| MSync off | 20.2 µs | 0.15 million |

Every program in an environment shares one wineserver, and Wine refuses to start a program whose MSync setting
differs from the server's (`msync_init Server is running with WINEMSYNC but this process is not`, exit code 1). This
happened when a game with MSync off started while Steam or another program ran with it on. Alloy now checks the
server before each start (its lock file, and the `wine-<inode>-msync` Mach service MSync registers) and follows the
running server, saying so in the game's log; the diagnostics explain the error in plain English if it still occurs.

## Cursor showing over games (2026-11-05)

Reported: the macOS arrow sometimes appeared over a running Unreal Engine game. Wine's Mac driver hides the cursor
once and remembers that it did; if macOS shows it again by itself, Wine never hides it again until the game changes
its cursor. `patches/wine/0006` hides it again at most every 0.25 s while the mouse moves and the game wants it
hidden, and keeps the game's window as the mouse target when the cursor is confined to it or a fullscreen game's
window has another window (menu bar, notification) over it.

Tested with `cursortest.exe` (a full-screen window that hides the cursor; GDI or Direct3D 11 through DXMT with the
hidden Metal HUD; with and without ClipCursor; with Unreal-style SetCursorPos to the centre every frame; as a child of
a launcher process that keeps running), with screenshots with and without the cursor around the pointer: before and
after the patch the cursor stayed hidden at all four edges, under the menu bar, after a notification and after
switching to another app and back; it showed only while another app was in front, as it should. With the patch it
was hidden in 60 of 60 screenshots taken while the pointer moved (no flicker). None of these reproduced the reported
case; after the patch the user reported the arrow no longer appears in the Unreal Engine game where they saw it.

## Looking around stuck left or right (2026-11-07)

Reported: in a game, turning the view left or right sometimes stopped while up and down still worked, as if the mouse
were stuck at the edge of the screen. Wine's Mac driver confines the cursor for ClipCursor with a window's mouse
confinement rect, which macOS limits to the window, so the cursor is held to the part of the game's rect inside the
window. To decide whether the cursor is pinned (and send the mouse's own motion instead of a position), Wine tested the
rect the game asked for. Games often clip to their whole monitor or to a rect a little larger than their window, so at
the window's edge the next position was still "inside", and Wine sent absolute moves to the same spot: no movement
that way. `patches/wine/0007` tests the region the cursor is really held in, read back from the window, and counts a
cursor within a point of its edge as pinned. Shipped in engine package `dxmt-0.80-cx26.3-3` (package -2 with only
`winemac.so` rebuilt).

Not yet tested in a game: the cause was found by reading the driver's code, and the fix builds and loads. Check it in
the game where it happened: windowed or borderless, turn left or right until the view would have stopped.

## Metrics shortcut showing nothing (2026-11-07)

Metal's HUD appears as it loads, so Alloy used to hide it in each process by posting the HUD's toggle notification.
That notification reaches every process with the HUD, so a second process (a launcher, then the game) flipped the
first one back, and the shortcut could then show metrics in one window while hiding them in another. libMTLHud reads
`MTL_HUD_HIDDEN=1` to load hidden (tested with a Metal test window: hidden at start, shown after one toggle), so every
process now starts hidden and the shortcut toggles them all together.

## Steam games and their settings (2026-11-07)

Started by an already-open Steam, a game inherited the environment Steam was opened with: a game set to Balanced ran
with Sharp's MetalFX 2× because Steam had been opened for another game that used Sharp (seen in the logs: the second
game's processes logged into the first game's session). Alloy 1.0 Beta starts Steam games itself when Steam is open,
and when it isn't, opens Steam quietly (`-silent`), waits for "Logged On" in Steam's `logs/connection_log.txt` and then
starts the game itself. Game Mode needs the game frontmost and fullscreen; a game started by Alloy is started from the
app the player just clicked. Not yet confirmed in `gamepolicyd`'s log for a Steam game.


## Steam's first-run installers (.NET, Visual C++, DirectX)

Before a game's first start Steam runs the installers in the game's `installscript.vdf` files and records each one under
`HKLM\Software\Wow6432Node\Valve\Steam\Apps\CommonRedist`. Microsoft's .NET Framework installer never finishes under
Wine, which left Steam stuck on "Installing…" (reported by a tester, with .NET and Visual C++). Before Steam or a game in
its environment starts, and while Steam is open whenever it finishes downloading a game, Alloy records the .NET, XNA and
DirectX entries as done (Wine Mono and Wine's own DirectX stand in), installs Wine Mono and Visual C++ itself when
automatic components are on, and records Visual C++ once Microsoft's runtime is installed. Checked: the record lands in
the 32-bit view Steam reads, in the same form Steam writes. Not yet confirmed by the tester in Steam.

## XNA games (Terraria): FNA graphics driver

Wine Mono 10.4.1 runs XNA games on FNA 25.11, whose default driver is SDL_GPU on Vulkan (MoltenVK). A tester's Terraria
crashed right after `vkCreateBuffer(): Only external memory handle type … MTLBUFFER … supported` (Apple M5). Alloy sets
`FNA3D_FORCE_DRIVER=D3D11`, so FNA draws through the game's Direct3D 11 path (DXMT). Tested with a small XNA program
built with Wine Mono's compiler: SDL_GPU/Vulkan, D3D11 and OpenGL all drew 240 frames on an M4; D3D11 started in 2.4 s
against 10.8 s for the default. Terraria itself has not been tested.

## Mouse wheel, trackpad and Magic Mouse in games (Poppy Playtime, reported 2026-11-09)

Reported: in Poppy Playtime a small flick of the wheel switched hands twice (on Windows it takes a firm flick),
touching a Magic Mouse switched hands, and scrolling made the camera jump. Many games, Unreal Engine ones among them,
treat every `WM_MOUSEWHEEL` as one step whatever its size, so what matters is how many wheel messages arrive.

Measured with a test program that logs wheel messages, raw input and the cursor, fed with scroll events posted to its
process (a wheel click, a quick three-click flick, a resting finger, a 70-point swipe with inertia, a reversal, a
sideways swipe). On engine package -3:
- macOS smooths each wheel click into a burst of about 20 scroll events (all with the click's timestamp, marked
  continuous, no gesture phase), and Wine sent each as a wheel message: 20 messages for one click, 30 for the flick;
- each small movement of a resting finger became a wheel message, and so did every inertia event after a swipe
  (about 30 more after the swipe stopped);
- every wheel message moved the Windows cursor to the Mac cursor's position, which turns the camera in mouse-look.

`patches/wine/0008` changes this while a game holds the cursor (clipped or hidden): one 120 step per wheel click,
one per 20 points of trackpad or Magic Mouse swipe, nothing for a resting finger, inertia ignored, and no cursor move.
After it, the same test gave 1 step for a click, 3 for the flick, 0 for the resting finger, 3 for the swipe with
nothing from its inertia, +1 −1 for the reversal and 1 sideways step, and the wheel's position stayed where the
game's cursor was. Windows that don't hide or clip the cursor (launchers, Steam) scroll smoothly as before: same
results as package -3. Shipped in engine package `dxmt-0.80-cx26.3-4`.

Not yet tested in a game or with a real mouse, trackpad and Magic Mouse: the events were synthetic, built from what
macOS delivers. Check it in Poppy Playtime: one wheel click should switch hands once, and touching the Magic Mouse
should do nothing.

### Scroll speed (added 2026-11-09)

Reported after engine -4: scrolling felt too slow. One step per wheel click is what Windows does, but macOS had been
sending 6 to 9 steps per click, so lists and zooming in games now move far less than before. Each game's page has a
**Scroll speed** setting (Scrolling, under More settings): 0.5× to 4×, default 1× (like Windows). Alloy passes it
as `ALLOY_SCROLL_SPEED_PERCENT` and engine package `dxmt-0.80-cx26.3-5` reads it (`patches/wine/0009`): a wheel click
gives that many steps, the fraction carried to the next click (at 1.5× clicks give 2, 1, 2, …), and a trackpad or
Magic Mouse swipe goes that much further. It changes nothing in windows that don't hold the mouse. Older engines don't
read it, so the setting is greyed out on them.

Measured with the same synthetic test: at 50% one click 1 step, three clicks 2 steps, the 70-point swipe 1 step and
the small reversal and sideways swipe nothing; at 250% three clicks 3 + 2 + 3 steps, the swipe 8, the reversal +4 −4
and the sideways swipe 3. Each step is sent as its own 120 message; Wine's server merges wheel messages a game hasn't
read yet into one with the total (360 for three steps), and raw input keeps them apart.

## Input delay (Brawlhalla, reported)

Brawlhalla itself hasn't been tested. DXMT 0.80 lets a game queue up to three frames ahead of the GPU
(`max_latency_ = 3`), which is most of the delay between a click and the screen. Engine package -4 adds a
`dxgi.maxFrameLatency` option to DXMT (`patches/dxmt`). Each game's "Frames prepared ahead" setting sets it: 2 by
default since Alloy 1.0.1, 1 for Low input delay (the fewest DXMT can queue), or not at all for the game's own. Games can't raise it again with `SetMaximumFrameLatency`.

Measured with a D3D11 test in Alloy on that engine, at 120 Hz with the display frame cap, timing when each frame's
GPU work finished after the game sent it: 33.0 → 16.6 ms at 120 fps, and 103.7 → 51.8 ms for GPU-heavy frames at
38.6 fps, with the same frame rate in that test. A later test (above, Alloy vs Highball) found 1 frame can cost up to about 2%.
Older engines don't have the option, so the setting isn't shown for them.

## Steam's window frame rate

Windows programs see the display's refresh rate: on a 120 Hz ProMotion display, display settings, DWM timing and
DXGI modes report 120 Hz and `DwmFlush` paces at 120 per second. Steam's window is Chromium, which the engine starts
with `--in-process-gpu --disable-gpu` (`patches/wine/0001`), so it draws on the CPU. Chromium's frame meter showed
86 to 96 FPS with dropped frames on the store page, so scrolling can feel uneven. Drawing on the GPU was tried in
engine builds: through Direct3D 11 (DXMT) the web helper crashed, through OpenGL it stopped responding, and through
Vulkan (MoltenVK) Steam's frame drew but its pages stayed black and at 1× scale. Steam keeps the CPU path for now.

## Direct3D 9, 32-bit games and first-play stutter (measured 2026-11-09)

Test Mac: M4 MacBook Pro. Programs written for these tests; no game was run.

**32-bit OpenGL and Direct3D 9.** Direct3D 9 games go through WineD3D, which draws with OpenGL. In a 32-bit game,
Wine's WoW64 layer has to give each mapped OpenGL buffer a low (32-bit) address, and on macOS it did that with a new
`mach_vm_remap` every time the game mapped a buffer, which WineD3D does on nearly every draw. A D3D9 test with 3000
draws and 8 layers per frame ran at 36 fps as a 32-bit program and 106–125 fps as a 64-bit one. Engine package
`dxmt-0.80-cx26.3-6` keeps the low mapping and reuses it while the buffer still sits on the same memory
(`patches/wine/0010`): 26008 of 26011 maps reused it, and the 32-bit test went from 36 to 47 fps with identical
pixels. 64-bit games are unchanged.
Engine package -10 takes a further 0.9 µs off each of those maps (below, "32-bit Direct3D 9: a kernel query on
every draw").

**DXVK for Direct3D 9: not shipped.** CrossOver's DXVK 1.10.3 was built (with fixes for newer MinGW headers, and
geometry shaders and cull distances turned off for MoltenVK). As a 64-bit program the same test ran at 119 fps,
no faster than WineD3D's 125. As a 32-bit program it fails to start: MoltenVK can't import host memory in WoW64
(`vkCreateBuffer`: only Metal buffer handles). WineD3D's own Vulkan renderer ran at 4.8 fps as 64-bit and hung as
32-bit.

**More memory for 32-bit games.** A 32-bit program gets 2 GB of address space unless its executable is marked
"large address aware". Alloy sets `WINE_LARGE_ADDRESS_AWARE=1` for 32-bit games (CrossOver's engine reads it in
`ntdll`), so they get 4 GB: a 32-bit test that reserves memory until it can't got 1,920 MB without it and 3,968 MB
with it. On by default; "More memory for 32-bit games" in a game's advanced settings turns it off, and engines that
don't read the variable don't show the switch.

**First-play shader stutter: nothing shipped.** DXMT converts shaders on a thread pool, but a draw waits for its
pipeline to finish. A patch that skipped draws whose pipeline wasn't ready yet was tried with a D3D11 test bringing
in 10 new shaders per frame (300 in all): the 30 frames took 275–375 ms instead of 540–610 ms, but the worst frame
got worse (48–79 ms instead of about 30 ms), and skipped draws leave objects missing for a frame. Not shipped. Alloy's
per-game shader caches (above) still remove the stutter from later plays.

## Steam in the background while you play (added 2026-11-09)

While a game runs in an environment, Steam's processes there (`steam.exe`, `steamwebhelper.exe`, `steamservice.exe`,
`steamerrorreporter.exe`) get macOS's background priority (`PRIO_DARWIN_BG`: lowest CPU priority, efficiency cores,
throttled disk and network), and get normal priority back when the game ends. Alloy finds them by the Windows path
and `WINEPREFIX` in each of the person's processes, checks every 3 seconds, and changes only their own processes. It
can be undone without administrator rights, unlike `nice`. Steam keeps downloading and its overlay and friends keep
working, more slowly. Settings > Playing turns it off.

Measured with a CPU-bound D3D9 test standing in for a game and busy processes standing in for a busy Steam (Steam
itself wasn't measured): alone 105 fps; with 4 busy processes 43 fps at normal priority and 102 fps at background
priority; with 8, 27 and 86 fps; with 12, 1.9 and 87 fps. Alloy also opens Steam with `-silent -nofriendsui`;
whether current Steam clients still honour `-nofriendsui` wasn't checked.

## Game controllers (added 2026-11-09)

A game's page lists the controllers macOS sees, and whether games will see each through XInput (Xbox controllers)
or DirectInput. "Test in Wine…" opens Wine's Game Controllers panel (`control joy.cpl`) in the game's environment,
which shows what games see and tests buttons and sticks. The engine's controller support is Wine's macOS IOHID bus;
its SDL bus isn't built in. Checked without a controller connected (the panel opens with empty lists); no controller
has been tested yet.

## Save backups (added 2026-11-09)

Before Alloy moves an environment to a newer game engine or moves it to the Trash, it copies the games' saves: each
Windows user's AppData (Roaming, Local, LocalLow), Documents and Saved Games, the shared Documents, and Steam's
`userdata`, leaving out caches, logs, temporary files, Steam screenshots, links and files over 1 GB. Copies go to
`Save Backups/<environment>/<date>/` next to the environments, the last 3 per environment; on APFS they are clones
and take no space until the game changes a save. The environment's menu has Restore Game Saves, which first backs up
the current saves, then copies the backup's files back (files it doesn't have stay). If a backup fails, Alloy asks
before going on without one.

On first start Alloy asks whether to keep backups on or turn them off; Settings > Game saves changes it later and
shows the backups in Finder. Checked with unit tests on made-up environments; not yet with a game's real saves.

## What games are told about the Mac, and how much of it they get (measured 2026-11-10)

Test Mac: M4 MacBook Pro (4 performance and 6 efficiency cores, 16 GB), engine package -6 and -7. Programs written
for these tests. Prompted by BeamNG.drive's menu warnings ("Your clock speed is below 2GHz", "Over 80% of your system
memory is used up", "Power not connected"); BeamNG itself wasn't run by Alloy's tests.

**Clock speed (fixed in engine package -7).** Windows programs saw 999 MHz in the registry (`~MHz`) and 2400 MHz from
`CallNtPowerInformation` and WMI: wineboot measures the time stamp counter, which Rosetta 2 runs at 1 GHz, and
Rosetta answers 2400 MHz for `hw.cpufrequency` on every chip. `patches/wine/0011` reads the cores' highest
performance state from the power manager's device tree node: all three now say 4464 MHz on the M4. The processor's
name stays "VirtualApple @ 2.50GHz"; that is Rosetta's own CPUID answer.

**AVX (fixed in Alloy).** With `ROSETTA_ADVERTISE_AVX=1` the processor reports AVX, AVX2, FMA, F16C, BMI1 and BMI2
(no AVX-512), and Alloy sets it for every game by default. But what Windows itself reports
(`IsProcessorFeaturePresent`, `GetEnabledXStateFeatures`) is filled in by the first process of a Wine session, and
Alloy started `wineboot`, installers and Wine's tools without the variable. A game started after one of them, while
its wineserver was still running, saw AVX in CPUID and "no AVX" from Windows (measured: AVX 0, AVX2 0, extended
state 0 against 1, 1, 7 in a session begun with the variable). Alloy now sets it for every Wine process on engines
that run under Rosetta; a game with "Advertise AVX" turned off still doesn't get it.

**Memory: left as it is.** Wine reports available memory as macOS's free plus inactive pages (3.1 GB of 16 GB when
BeamNG warned). macOS's own "memory free percentage" was 39% at that moment, but that figure counts every page that
isn't wired or compressed, including memory apps are using, so it isn't what Windows means by available. Counting
free pages, file cache and purgeable memory instead, as Activity Monitor does, gave a lower number than Wine's in a
later reading (5.2 against 6.2 GB). Wine's figure is a fair one, and BeamNG's memory warning was about a Mac that
really had little free memory.

**Power.** `GetSystemPowerStatus` follows the Mac: on battery it says so. A MacBook doesn't slow down on battery
unless Low Power Mode is on, which Alloy already warns about.

**Processor speed in Wine.** A loop of integer and floating-point work, counted for 4 seconds, as a native arm64
program, an x86-64 Mac program under Rosetta 2, and a Windows program in Alloy:

| Threads | Native arm64 | Rosetta 2 (Mac program) | Alloy (Windows program) |
|---|---|---|---|
| 1 | 6812 /s | 5517 /s | 6408 /s |
| 4 | 23831 /s | 19131 /s | 20977 /s |
| 10 | 47822 /s | 41605 /s | 42927 /s |

Windows programs get the same speed as any other Rosetta program on all ten cores (the small lead is the compiler,
MinGW against Clang). Alloy ran at 88 to 94% of native speed in this test: 94.1% on one thread, 88.0% on four
and 89.8% on ten (Rosetta 2 Mac program: 80 to 87%). This is processor work only, in a simple loop, which is
Rosetta's best case; it says nothing about graphics, and real game code is usually slower to translate. Wine takes
nothing away, and there is no faster way to run x86 code on Apple silicon. All ten cores are reported with the same efficiency class, and macOS,
not the game, decides which threads run on performance cores.

**Graphics memory.** Through DXMT a game sees "Apple M4" with 6062 MB of dedicated video memory and a budget of
12124 MB, which is half of, and all of, Metal's recommended working set on this 16 GB Mac. Feature level 11_0.

**Not re-measured.** CrossOver is no longer installed on the test Mac, so the comparison of 2026-10-31 (Alloy's
DXMT path about 2% ahead of CrossOver's best path in Superposition) wasn't repeated. DXMT 0.80 is still the newest
DXMT release.

## 32-bit games: x87 math under Rosetta 2 (measured 2026-11-10)

Rosetta 2 translates SSE math to the Mac's own floating point but runs the older x87 instructions in software, a known
limit that others have met (an old game stuck below 5 fps on its audio library's x87 code; the `rosettax87` project,
which replaces Rosetta's x87 routines and only works on one macOS build). Alloy can't change Rosetta or the game's own
code, but Wine's 32-bit Windows libraries were themselves compiled to x87, the compiler's default for 32-bit. A
32-bit test program, same source, in Alloy on an M4:

| Work | Built for x87 | Built for SSE2 |
|---|---|---|
| 4×4 matrix times vector, 100,000 per loop | 12 loops/s | 1767 loops/s |
| Square root, multiply and divide in doubles | 23 loops/s | 7861 loops/s |

Engine package -7 builds all of Wine's 32-bit libraries with `-msse2 -mfpmath=sse` (`scripts/build-wine.sh`), as
Valve's Proton does on Linux. DXMT's 32-bit libraries already were. Measured on the same Mac, engine -6 against -7:

- The 32-bit Direct3D 9 test (3000 draws, 8 layers): 46–47 fps → 59–63 fps, pixel-identical. With the mapping fix of
  package -6 that is 36 → about 60 fps.
- Calls from a 32-bit program into Wine's C library (`msvcrt.dll`, `ucrtbase.dll`), per millisecond: `sin` 1282 →
  13258, `cos` 1315 → 10413, `tan` 774 → 10284, `pow` 542 → 5703, `exp` 1425 → 8271, `log` 1349 → 13063, `atan2`
  943 → 6139; `sqrt`, `floor` and `ceil` about the same.
- Of 165 results compared, 157 are bit-identical and 8 differ by one unit in the last place, the difference between
  rounding once in SSE and twice through x87.
- A new environment is still created correctly, and 32-bit `cmd`, `reg` and the 4 GB memory test run as before.

What it doesn't change: the game's own x87 code runs as slowly as before, so a 32-bit game that does its physics or
audio in x87 gains only for the time it spends in Wine. 64-bit games never used x87. `winegstreamer.dll` (32-bit) is
still the -6 build. No game has been measured with it yet.

## After Rosetta 2: what was checked (2026-11-10)

Apple keeps Rosetta 2 fully available through macOS 27 and, from macOS 28, only a subset meant for older Mac games;
nothing says that subset will run Wine. The engine today is x86-64 Wine translated by Rosetta.

- **CodeWeavers' sources.** Their ARM64 work (a CrossOver Preview with native ARM64 Wine, a custom FEX build and
  ARM64 DXMT, July 2026) isn't published as source yet: the newest source release is still 26.3.0, the one this engine
  is built from. Its Wine has the basic Apple ARM64 signal code but no FEX and no support for a translator's
  run-time code generation on macOS.
- **What others ship.** MetalSharp Wine (source public, AGPL-3.0 for its own parts) is Wine 11.20 built for ARM64
  macOS with FEX as ARM64EC and WoW64 modules, without Rosetta and without the chips' hardware memory-ordering mode.
  Its own figures on an M4: an x86-64 workload takes 1.67 times as long as native, a 32-bit one 2.42 times. Rosetta
  took 1.07 to 1.23 times in Alloy's own test above, so for a game's own code the open path is slower today, though
  Wine's and the graphics layer's code would run native.
- **Tools.** Building ARM64 Wine needs an ARM64 Windows compiler (llvm-mingw); this Mac has only the x86 MinGW.
- **A native server for translated games: tried, not shipped.** WineForge has an unmerged proposal to run only
  `wineserver` as ARM64 while games stay under Rosetta, with 47.6 → 80.6 fps claimed for one game. The same idea was
  built from this engine's source (the server reports x86-64 machines and treats its clients as translated): it runs,
  MSync included. Calls per second from a test program, x86-64 server against ARM64 server: one thread, between −10%
  and 0% on eight kinds of call; four and eight threads at once, between −11% and +14% with no pattern. No gain
  that these tests can show, so the engine keeps its x86-64 server.

Plan: stay on Rosetta while macOS 27 is current, and move the engine to ARM64 Wine with FEX when CodeWeavers
publishes those sources, measuring game code speed against Rosetta before switching anyone over.

## A hitch every 30 seconds: registry saves (fixed in engine package -7, 2026-11-10)

The MacGamingFixes project reported three problems in CrossOver's Wine, which this engine is built from: a freeze
about every 30 seconds, late packets on Wi-Fi, and crackling audio. Each was checked here on the M4.

**Registry saves: confirmed and fixed.** Every 30 seconds wineserver rewrites each registry branch that changed, the
whole file, and answers no request meanwhile, so every program in the environment stops. A test program that calls
the server in a loop while another thread changes a registry value twice a second, 95 seconds, 3.3 MB `system.reg`:

| Engine | Stops over 2 ms | Length |
|---|---|---|
| -6 | 3 (at each save) | 27.4, 27.1 and 26.4 ms |
| -7 (`patches/wine/0012`) | 3 | 7.1 ms at the first save, then 2.7 and 2.7 ms |

With package -7 the save is written by a forked copy of the server while the server goes on; what remains is the
fork. The registry on disk was checked during the run, after the server exited, and for a newly created environment.
The stop grows with the registry: MacGamingFixes measured about 240 ms for Steam's 12 MB `system.reg` on their Mac;
that size wasn't measured here.

**Wi-Fi: not reproduced, nothing changed.** Their finding is that the Wi-Fi chip holds packets up to 25 ms unless a
socket asks for a real-time service class. Pinging the gateway ten times a second, best effort against the voice and
responsive-data classes, 240 pings each: median 4.3 to 4.5 ms and none over 15 ms in every class. The Mac was on an
iPhone hotspot, which may not behave like a home router, so this isn't a verdict on their result.

**Audio: not reproduced, nothing changed.** Wine's CoreAudio driver uses 10 ms periods and leaves CoreAudio's block
size at its default (512 frames, 10.7 ms at 48 kHz). A silent event-driven stream on the built-in speakers at 48 kHz,
writing one period per wake-up for 15 seconds: 1501 wake-ups, the buffer never ran dry, longest gap 12 ms. Their
report concerns Bluetooth headsets and USB microphones, which weren't tested.

## Hardware ray tracing (checked 2026-11-15)

Windows games ask for ray tracing through DirectX Raytracing (DXR), part of DirectX 12, or through Vulkan's ray
tracing extensions. Apple's graphics chips trace rays in hardware from the M3 on. What can carry a game's request
to Metal on this engine:

| Path | Ray tracing |
|---|---|
| DXMT 0.80 (DirectX 10/11) | None: no DirectX 12 |
| DXMT unreleased code (DirectX 12 in progress, 408 commits after 0.80) | None: the device stops at `ID3D12Device4` and the command list at `ID3D12GraphicsCommandList2`; DXR needs `Device5` and `CommandList4` |
| MoltenVK 1.4 (Vulkan) | None: only `VK_KHR_deferred_host_operations`; the acceleration structure work has been an open draft since 2025 |
| Wine's vkd3d (DirectX 12 on Vulkan) | None, and it sits on MoltenVK |
| Apple's D3DMetal (DirectX 11/12), supplied by the person | **Yes** |

Measured on the M4 with D3DMetal 3.0 (the Game Porting Toolkit app's own Wine 7.7) and a DirectX 12 program written
for the test:

| `D3DM_SUPPORT_DXR` | Raytracing tier reported | Acceleration structures for 80,000 triangles |
|---|---|---|
| not set | 1.1 | built on the GPU, 58 ms |
| `1` | 1.1 | built on the GPU, 34 ms |
| `0` | not supported | — |

The device also reports feature level 12_2 and shader model 6.6. The bottom-level structure took 7.6 MB.

Alloy now has a "Hardware ray tracing (DirectX 12 games)" switch in a game's advanced settings, shown when the game
uses D3DMetal on an M3 or later, on by default; it passes `D3DM_SUPPORT_DXR=1` or `0`, so the game's ray tracing
options follow the switch. For a game on DXMT the page says why it has none.

Not tested: tracing rays from a shader (that needs a DirectX shader compiler to make the test's DXIL shader, which
this Mac doesn't have), any game, D3DMetal layered on Alloy's own engine, and the frame rate with ray tracing on.
Superposition ran at about 38 fps without ray tracing on this Mac, so expect ray tracing to need low settings and
MetalFX upscaling.

### Rays traced and checked (2026-11-15)

With Microsoft's DirectX Shader Compiler 1.9.2609 (run under Wine) two shaders were compiled and run on the M4
through D3DMetal 3.0, `D3DM_SUPPORT_DXR=1`, against a scene of 80,000 triangles. Every ray's result was read back
and compared with what the scene must give:

| Way of tracing | 256 × 256 rays over and around the scene | 2048 × 2048 rays, all over the scene |
|---|---|---|
| Inline ray queries in a compute shader (DXR 1.1, shader model 6.5) | 40,000 hits, 25,536 misses, 0 wrong | 4,194,304 hits, 0 wrong, 6.5 ms (about 650 million rays per second) |
| Ray tracing pipeline with `DispatchRays`: ray generation, closest hit and miss shaders (DXR 1.0, library 6.3) | 40,000 hits, 25,536 misses, 0 wrong | 4,194,304 hits, 0 wrong, 7.0 ms (about 600 million rays per second) |

So hardware ray tracing works end to end for a Windows program on this Mac through D3DMetal. The rays here are
simple and parallel; a game's rays cost far more. Still not tested: any game, and D3DMetal layered on Alloy's own
engine (the test used the Game Porting Toolkit app's Wine 7.7).

### The Alloy Ray Tracing tag (2026-11-15)

A game that is given the ray tracing hardware carries Alloy's tag: the Flake mark in white on a black pill, with
"Alloy Ray Tracing" beside it. Black and white only. It applies when the game uses DirectX 12 (from Alloy's scan of
its files), runs on D3DMetal on an M3 or later, and has its ray tracing switch on.

- **Over the game as it starts.** Five seconds after launch a clear, click-through panel in the top left corner of
  the main screen plays the tag's arrival (the pill pops up with the mark alone, its feathers land one after another
  and the beak last, then the mark moves aside as the words open out), rests, and fades after about five seconds.
  The panel sits above other windows, never takes focus and ignores the mouse. Settings > Playing turns it off. It is
  timed from the launch, not from the game's first frame, which Alloy can't see.
- **On the game's page**, beside the status, with the same arrival; **on its cover** in the library, the mark alone.

Checked: the panel was opened from the built app, appeared at the top left at screen-saver level, and removed itself.
Not checked: over a running game, and over a game in exclusive fullscreen, where macOS may keep other windows off
the screen. The tag says what Alloy gives the game; whether the game draws with ray tracing is its own setting.

### Fullscreen at another resolution: scaled, no display mode change (2026-11-16)

Reported with BeamNG.drive on a 14-inch MacBook Pro set to 1800×1169: borderless at 1800×1169 looked right, but
exclusive fullscreen (the game picked 1512×945 and 1352×878) left the picture in a corner of the screen or with
the interface and camera off. Wine's Mac driver handles such a request by capturing the display and switching its
mode, which goes wrong on these displays.

Alloy now sets Wine's `EmulateModeset` (`HKCU\Software\Wine\X11 Driver`, read by Wine 10 and later on every
platform) once in each environment before a game starts. The display stays as it is: the game is told the screen
has the size it asked for, its window covers the real screen, the picture is scaled to fit with its shape kept,
and pointer positions are scaled to match.

Measured with engine `dxmt-0.80-cx26.3-7` and a Direct3D 11 test in exclusive fullscreen at 1512×945 on the
1800×1169 desktop, MetalFX upscaling on:

| | As before | With `EmulateModeset` |
|---|---|---|
| What the program is told the screen is | (it stopped answering during the mode switch) | 1512×945 |
| Its window on the Mac | 1512×945 at captured-display level, black | 1800×1169, normal level |
| Picture | not drawn | whole picture on screen, all four corners and the border, 22-point bars above and below |
| Pointer at (639, 666) on the Mac | | reported at (537, 541): scaled and offset for the bars |

Not tested: BeamNG.drive itself or any other game; an external display; the Game Porting Toolkit's Wine 7.7, which
ignores the setting. With engines up to -7 the scaling to the screen uses a nearest-pixel filter (see below), so a
fullscreen resolution that is not a whole fraction of the desktop's looks rough; engine -8 scales those smoothly.

### MetalFX upscaling: whole factors only (2026-11-16)

Reported: with MetalFX upscaling at 1.5× (1800×1169 → 2700×1753) everything looked grainy, "as if there is no
smoothing". Cause: Wine's Mac driver enlarges a game's Metal layer to the display's pixels with a nearest-pixel
filter (`magnificationFilter = kCAFilterNearest`). At 2× on a 2× Retina display the upscaled frame matches the
display's pixels one for one. At 1.5× it does not: 2,700 pixels are spread over 3,600, so one pixel in every three
is doubled, over the whole picture. A Direct3D 11 test picture (text, thin lines, a noisy patch) captured at 1.5×
and 2× showed the uneven edges at 1.5× and clean ones at 2×.

Alloy now offers 2× and 3× only, and a saved 1.5× is read as 2×. The cost is the larger MetalFX output (about 2 ms
of GPU time per frame at full Retina size); the game still renders at its own resolution. Engine -8 (below) adds the
smooth filter for in-between sizes; the 1.5× choice stays off because older engines lack it.

### Smooth scaling at in-between fullscreen resolutions: engine dxmt-0.80-cx26.3-8 (2026-11-16)

A game in fullscreen at a resolution other than the desktop's is drawn at that resolution and stretched over the
screen by Core Animation. Wine's Metal layer used nearest-pixel filtering, so at an uneven ratio some rows and
columns were doubled and others not, and text and edges looked grainy. `patches/wine/0013` makes the layer choose its
filter whenever the drawable, the layer or the window's backing scale changes: linear for uneven ratios, nearest for
whole-number ratios, where it is exact. It covers DXMT, D3DMetal and MoltenVK, which all draw into that layer.
Engine -8 is -7 with only `winemac.so` rebuilt.

Measured with the Direct3D 11 fullscreen test (text, thin lines, checker and noise patches) on the 1800×1169 desktop
(3600×2338 pixels), `EmulateModeset` on, -7 against -8:

| Game resolution | Ratio | -7 | -8 |
|---|---|---|---|
| 1280×800 | 2.81 | uneven, blocky strokes on text and lines | smooth text and lines |
| 1800×1169 | 2 | sharp | sharp; the whole capture is byte-identical to -7's |

Both ran 840 frames in 7 s without errors. Not tested: any real game, D3DMetal or MoltenVK games, an external
display.

### D3DMetal in the graphics backend list (2026-11-16)

The game editor listed only the graphics paths of the game's current engine, so D3DMetal, which lives in its own
engine (the Game Porting Toolkit's Wine), never appeared for a game on Alloy's engine. The list now also shows
DXMT and D3DMetal from other installed engines, named with their engine. Choosing one asks first, then moves the
game to its own environment on that engine (reused if it was made before); the old environment stays with its
saves. Without D3DMetal on the Mac, a line under the list offers to add it. Built and unit-tested; the switch was
not clicked through in the app.

## 32-bit Direct3D 9: a kernel query on every draw (engine dxmt-0.80-cx26.3-10, 2026-11-23)

Test Mac: M4 MacBook Pro on the charger, engine -9 against -10 (which is -9 with only `opengl32.so` rebuilt), runs
alternated. The test programs and a runner are in `Tests/engine/`; no game was run.

**Where the 32-bit time went.** The same Direct3D 9 test (`d9bench`: 8 layers, each quad written into a dynamic
vertex buffer and drawn on its own) ran at about 37 fps as a 32-bit program and 72 fps as a 64-bit one at 6000
draws a frame. Sampling the process shows nothing useful (Rosetta 2 hides the stacks), so single calls were timed
from a 32- and a 64-bit program (`callcost`):

| Per call | 32-bit, -9 | 64-bit |
|---|---|---|
| System call (`NtQueryPerformanceCounter`) | 0.105 µs | 0.05–0.08 µs |
| OpenGL call (`glGetError`) | 0.065 µs | 0.035 µs |
| Whole-buffer `glMapBufferRange` + unmap, unsynchronized | 1.22 µs | 0.09–0.13 µs |

Switching between 32- and 64-bit code costs little; mapping a buffer costs 1.1 µs more. WineD3D maps its whole
streaming buffer once per draw (write, flush explicit, unsynchronized), and each 32-bit map asked the kernel which
VM object backs the driver's memory (`mach_vm_region`, the check `patches/wine/0010` added so its reused low mapping
is never stale). That query alone costs 0.73 µs under Rosetta 2; `mach_vm_page_info` and `proc_pidinfo` cost the same.

**Fixed in engine package -10.** `patches/wine/0014` skips the query when the answer can't have changed: an
unsynchronized map that keeps the buffer's contents must return the memory the GPU reads from, which the driver can't
replace without waiting for the GPU. Re-specifying the buffer (which already drops Wine's record of it), invalidating
it, GL writes into it (`glBufferSubData`, `glCopyBufferSubData`) and every other kind of map still check.

| 32-bit test | -9 | -10 |
|---|---|---|
| Whole-buffer map + unmap | 1.22 µs | 0.32 µs |
| `d9bench`, 6000 draws (4 runs each) | 38.6–39.0 fps | 49.4–50.2 fps |
| `d9bench`, 3000 draws (2 runs each) | 68.6–75.0 fps | 90.0–94.4 fps |

Frames are pixel-identical (same checksum). 64-bit `d9bench` is unchanged (81.4–84.7 fps on both). A buffer test
(`bufstress`: re-specify, sub-data, copy, every kind of map, and draws into an off-screen framebuffer that keep the
buffers busy, each buffer read back and compared with a copy kept by the test) ran 5 seeds × 20,000 operations as a
32-bit program on -10 with 0 mismatches and no GL errors; in a traced run 685 of 1213 unsynchronized maps skipped the
query. The 32-bit test still runs at about 60% of the 64-bit one at 6000 draws; the rest of that gap isn't measured
yet. Not tested: any real 32-bit game.

## MSync: "node memory pool exhausted" (engine dxmt-0.80-cx26.3-11, 2026-12-01)

Reported from a diagnostic report (10 Beautiful Postcards through Steam, DXMT, engine -10, M3 MacBook Air): its last
400 log lines were all `msync: warn: node memory pool exhausted`.

**Cause.** A wait on several objects (`WaitForMultipleObjects`, and every alertable wait, which also waits on the
thread's APC object) sends its registration to the wineserver and spins until the server has handled it. If one of
the objects was signalled during that spin, ntdll went back to try the objects again without telling the server. The
server still handled the registration afterwards and put the thread on each object's wait list, and nothing took
those entries out. Their pool holds 524,288; past that each new entry is a separate allocation and a warning line,
the lists keep growing, and every wait that walks them gets slower. The server also missed the first object when it
found the second one already signalled (`i > 1` where `i > 0` was meant).

**Fixed in engine package -11.** `patches/wine/0015`: ntdll sends the same removal it sends after a normal wake, and
the server's off-by-one is corrected. Package -11 is -10 with only `ntdll.so` and `wineserver` rebuilt; built without
0015 in the same folder and with the same flags, both files came out byte-identical to -10's.

Test Mac: M4 MacBook Pro on the charger, -10 and -11 unpacked from their packages (and -11 also installed through
`alloyctl install-runtime` from a local server), runs alternated, `Tests/engine/run.sh`. Waits per run moved with how
busy the Mac was, so the ranges are wide; in every back-to-back pair -11 completed 1.6 to 2.2 times as many:

| 15 s, 4 threads (`waitrace`) | -10 | -11 |
|---|---|---|
| 64-bit: waits | 0.73–1.45 million | 1.21–3.13 million |
| 64-bit: pool warnings | 1.1–3.8 million | 0 |
| 64-bit: threads stopped in | 64–569 ms | 51–61 ms |
| 32-bit: waits | 1.29–1.37 million | 2.32–2.36 million |
| 32-bit: pool warnings | 3.4–3.7 million | 0 |

`waitcheck` (semaphore tokens neither lost nor duplicated over 400,000 waits, a mutex taken through multi-object waits
keeping a counter exact, 1,000 APCs delivered to alertable waits) passes on both, 64- and 32-bit. Steam (a copy of a
signed-in environment, games left out) ran 2.5 minutes on each with no warnings, MSync errors or crashes; idle Steam
doesn't trigger the leak, so in the report it most likely came from the game. Not tested: the game in the report.
Until -11 is installed, setting the game's Synchronisation to Off (with Steam quit first, since every program in an
environment shares the server) avoids it.

## Chromium games: an empty window (Alloy 2.1.3, 2026-12-04)

A user's report from Disillusion ST (Steam app 2775370, engine -11, M3 MacBook Air): the game started, its music
played and it took input, but the window showed only its title bar and buttons with nothing behind them, and full
screen was blank. The log had `err: CreateSwapChain: cross-process swapchain not supported yet` from DXMT, then
`eglCreateWindowSurface failed with error EGL_BAD_ALLOC` from Chromium.

Cause: the game is built on Chromium (NW.js runs RPG Maker MV and MZ games; Electron runs others). Chromium draws in
a separate GPU process into the window its main process owns. DXMT refuses a swapchain for another process's window
(`src/d3d11/d3d11_swapchain.cpp` in v0.80), and Wine's Mac driver can't show drawing from another process anyway, so
nothing reaches the window. Steam's window has the same cause; the engine starts its web helper with
`--in-process-gpu --disable-gpu` (`patches/wine/0001`).

Fix: when the program Alloy starts sits next to NW.js's `nw.dll` or `nw_elf.dll`, or next to Electron's
`resources/app.asar` (or `resources/app/package.json`), `icudtl.dat` and a V8 snapshot, Alloy adds `--in-process-gpu`
to its arguments (`ChromiumGame`), unless the game's own arguments already choose (`--in-process-gpu`,
`--disable-gpu`, `--single-process`). Chromium then draws in the process that owns the window, on the GPU. Programs
that only embed Chromium for menus (CEF, `libcef.dll`) draw their own frames and are left alone. Diagnostics explains
the DXMT line and points to the switch for a game Alloy doesn't recognise.

Tested on an M4 MacBook Pro with engine -11 on DXMT, using NW.js 0.55.0 (laid out as RPG Maker games ship it, with
`nw.exe` renamed `Game.exe`) and a WebGL test page:

| Start | DXMT error | WebGL renderer | Frame rate (120 Hz display) | Window |
|---|---|---|---|---|
| As before | Yes, with `EGL_BAD_ALLOC` | ANGLE on DXMT | 117 | Title bar only, see-through |
| `--in-process-gpu` (through Alloy's own launch code) | None | ANGLE on DXMT | 116 to 117 | Page drawn |
| `--in-process-gpu --disable-gpu` | None | SwiftShader (CPU) | 116 | Not checked |
| `--disable-gpu` | None | SwiftShader (CPU) | 116 | Not checked |

The window was checked with a capture of that window alone. Not tested: Disillusion ST itself, an Electron game, and
graphics paths other than DXMT.

## Chromium games: old NW.js and Electron, and every version since (Alloy 2.1.4, 2026-12-06)

A user's report from Dujanah (Steam app 681240) on Alloy 2.1.3: the game ran for about ten seconds and then closed
itself. The log showed Alloy's `--in-process-gpu` on its command line, ten `eglCreateWindowSurface failed with error
EGL_BAD_ALLOC` lines, then `FATAL:browser_process_impl.cc(1344) Check failed`. The line numbers match NW.js 0.23.

Cause: Chromium 63 and older (NW.js 0.27 and older, Electron 2 and older) show their picture through DirectComposition,
which Wine doesn't have. ANGLE's swap chain fails (`rx::SwapChain11::reset … HRESULT: 0x80004001`) and the window
stays black or white. With the GPU in the main process, some of these games then stop themselves. Chromium 64 and
newer check for DirectComposition themselves and fall back to an ordinary swap chain.

Fix: for Chromium 63 and older Alloy also adds `--disable-direct-composition` (`ChromiumGame`), unless the game's own
arguments have it. Alloy reads Chromium's version from its version string in `nw.dll` (NW.js) or the program itself
(Electron). It reads only builds without `v8_context_snapshot.bin`, because every build that has that file is newer.
Each file is read once per run of Alloy (about 50 to 175 ms on an M4). If the version can't be read, Alloy leaves
the switch out, as in 2.1.3. Diagnostics explains the `SwapChain11` line and points to the switches for a game Alloy
doesn't recognise.

The switch is not given to newer versions. On Chromium 64 to 69 it shifts the colours of the whole picture: the test
page's background (25,77,203) came out as (2,20,154) on NW.js 0.28 and 0.29, and as (8,47,255) on 0.33. Those
versions run many RPG Maker MV games.

Tested on an M4 MacBook Pro (120 Hz display) with engine -11 on DXMT, using a WebGL test page laid out as RPG Maker
games ship NW.js (`nw.exe` renamed `Game.exe`), or as an Electron app in `resources/app`. Each window was captured
alone and its pixels checked:

| Runtime (Chromium) | No switch | `--in-process-gpu` | `--in-process-gpu --disable-direct-composition` |
|---|---|---|---|
| NW.js 0.23.7 (59) | Black, `EGL_BAD_ALLOC` | Black, `EGL_BAD_ALLOC` | Right, 65 to 118 FPS |
| NW.js 0.26.6 (62) | Black | Black | Right |
| NW.js 0.27.5 (63) | Not run | Black | Right, 118 FPS |
| Electron 2.0.18 (61) | White | White | Right, 118 FPS |
| NW.js 0.28.3 (64) | Not run | Right | Wrong colours |
| NW.js 0.29.4 (65) | Right | Right | Wrong colours |
| NW.js 0.33.4 (69) | Right | Right | Wrong colours |
| NW.js 0.55.0 (92) | Empty, DXMT cross-process error | Right | Right |
| NW.js 0.80.0, 0.100.0 (117, 137) | Black | Right, 116 to 118 FPS | Not run |
| NW.js 0.110.0, 0.119.0, 0.120.0 (147, 156, 157) | Not run | Right, 113 to 119 FPS | Not run |
| NW.js 0.121.0 (158, newest) | Black | Right, 115 FPS | Not run |
| Electron 38.8.6 (140) | Not run | Right, 118 FPS | Not run |
| Electron 45.6.1 (156, newest) | Black | Right, 119 FPS | Not run |

WebGL ran on the GPU through DXMT in every run (`ANGLE … Apple M4 … Direct3D11`). Electron 45 and NW.js 0.121 first
showed a black or hidden window in runs made while something else may have covered the screen. Every run of them
since, including a fresh copy of NW.js 0.121, drew correctly, so those early runs aren't counted above.

Electron 45 found a second problem, unrelated to graphics. When Alloy started it, it stopped at once with
`Uncaught Error: open EBADF` while Node.js started. Alloy reads a game's output through pipes, and under Wine
Electron 45's Node.js (24) fails on a pipe: on stderr it stops at start, and on stdout it hangs at its first
`console.log`. Electron 38 and 2 ran with pipes. With regular files as stdout and stderr, Electron 45 ran, logged
and drew. A socket failed like a pipe. A terminal (pty) worked, but macOS drops what's still buffered in a pty once
the program closes, which would lose a crashing game's last lines.

Fix: for NW.js and Electron games Alloy now gives the game two temporary files as stdout and stderr and reads them as
they grow (`LaunchCommand.outputToFiles`). Alloy knows a game has ended through a pipe given as its standard input:
every process of the game inherits it and never reads it, and the end Alloy keeps reports EOF when the last one has
exited, which is how the pipes worked before. The files are deleted once read. Other games keep pipes. Through
alloyctl, Electron 45 then drew, logged all 31 of its lines, and its session ended when it quit. The other eight
runtimes in the table drew correctly through alloyctl with the switches above, with no temporary files left after.

Not covered: a game started with the Play button inside Steam's own window, because Alloy doesn't build that command
line. Games in Alloy's library, including Steam games, start through Alloy and get the switches. Not tested: Dujanah
itself, other graphics paths than DXMT, and 32-bit NW.js builds.

## Game Mode stayed off for some game starts (2026-12-09)

Seen with Hogwarts Legacy started from Alloy through Steam: the game was frontmost and fullscreen, and `gamepolicyd`
never logged "Found game" for it, so Game Mode stayed off for the whole session. Steam's own programs in the same
session were recognised.

**Cause.** Each program's games-category bundle (`patches/wine/0003`) held a hard link to the one Wine loader file.
macOS finds a process's bundle from the path of its executable, and for a file with several names it may come back
with any of them. A game starts while Steam's helpers and Wine's own programs start through their links to the same
file, so the game was sometimes taken for one of them. Reproduced with a small Direct3D 12 test program started
under full processor load: 3 starts in 10 recognised with the hard links (9 in 10 on an idle Mac), 27 in 27 with
copies.

**Fix.** `patches/wine/0016`: the bundle gets its own copy of the loader (a clone on APFS, no space used); a hard link
left by an earlier engine is replaced the next time the program starts. Needs a new engine package: the fix is in
ntdll.so. Not yet in a released engine. Game Mode still needs the game frontmost and fullscreen; macOS pauses it
whenever another app is in front.
