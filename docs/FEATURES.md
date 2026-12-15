# Implemented vs planned

"Implemented" means the code exists and is covered by automated tests or was checked in the running app.
Anything that needs a real Wine runtime is marked **unverified** until it has been run against one.

## Implemented

### Simple mode and setup
- Three places: **Games**, **Setup**, **Advanced** (environments, diagnostics, performance and settings behind one tab)
- One-click game engine install from a `components.json` the release points to: download with progress, SHA-256 check,
  unpack only a package with one runtime folder and no links leaving it, record the installed package, offer updates
  (tested end to end from a local server; `scripts/package-runtime.sh` builds packages with their licence texts)
- Rosetta 2 card in Setup when it is missing; installs with Apple's `softwareupdate` after the person agrees to Apple's
  licence (**unverified**: this Mac already has Rosetta)
- Windows components found from each game's files and installed into its environment before the first start: Visual C++
  (Microsoft, checksum-pinned) and Wine Mono for .NET programs (WineHQ, checked against the checksum the runtime's
  `appwiz.cpl` pins). Detection tested on real games; Wine Mono download, install and a .NET test program verified
- Install a game from its `setup.exe` or `.msi` into its own environment; the game is found among the new programs
  (logic tested; **unverified** with a real installer)
- Install an app or game that a developer hands out as an `.msix` / `.appx` package or bundle: the manifest is read
  (desktop programs only; UWP, ARM-only and encrypted Store / Xbox packages are refused with an explanation), every
  file name is checked before unpacking, and the program is unpacked into `Program Files` in a new environment and
  added to Games or Apps without running it (tested with generated packages; **unverified** with a real third-party
  package)
- Drag a folder, `.exe`, setup file or app package onto the Games page
- Terms of use on first launch (accept or quit; asked again when `Terms.version` rises) and a six-step Graphics Guide,
  opened from the game page, Setup and Settings; `alloyctl write-docs` writes both as Markdown for the website, and a
  test keeps `docs/` in step with the app
- Download retries on dropped connections and TLS errors; plain error messages in the app and `alloyctl`
- Game page: Play, Battery Saver (displays above 60 Hz) / Balanced / Sharp, Compatibility mode, problems with one-click fixes; each
  graphics setting is one short line with its explanation behind "How it works"; scrolling, controllers, the full
  editor, components and log under **More settings**
- `scripts/release.sh`: `.pkg` installer and `.dmg`, Developer ID signing and notarisation when credentials are given
  (**unverified** without a Developer ID). The `.pkg` refuses Intel Macs and macOS before 14, shows the terms, installs the
  app, Rosetta 2 and the terms record, then opens Alloy (built and inspected; its postinstall dry-run tested; a real
  install is **unverified**: it needs an administrator password)
- Setup where you are: when Rosetta 2 or the game engine is missing, the library and every game's page show a card
  whose button installs everything there and shows the progress; pressing Play, the sidebar status, the Steam/Epic
  sheet (which also installs Steam or Epic itself) and the Environments page ask on the spot instead of opening the
  Setup page (built and checked in the app up to the question and the card; a full install from the card was
  **not run**, it uses the same `SetupRunner` as the wizard)
- Setup wizard (Welcome, Terms, Install, Ready). **Install Everything** checks the Mac and free space, installs
  Rosetta 2 and the game engine, and downloads the Visual C++ and Wine Mono installers ahead. It opens on first launch
  (until the terms are accepted) and from Setup; it no longer opens by itself after that. Its `SetupRunner` was tested
  end to end with `alloyctl setup` in an empty home folder (engine from a local server)

- Game stores in Setup: Steam, Epic Games Launcher, EA app, Ubisoft Connect, GOG Galaxy, Battle.net, each installed from
  its publisher's own hosts into its own environment (Steam verified to its sign-in window; the others **unverified**).
  A network check names a network that blocks a store (verified against a FortiGuard filter)
- ⌥⌘M shows or hides a running game's metrics (Metal HUD), hidden at start (verified with a Metal test app)

### Library
- Add a game from a folder; ranked `.exe` detection (PE header, architecture, Unreal Engine layout, redistributables ignored)
- Edit name, executable, environment, runtime, arguments (quoted parsing, never passed to a shell), environment variables, artwork
- Remove entry only (game files never touched); persistence with corrupt-file backup
- After a game closes, "Did the game work well?" along the bottom of the window: Yes, No (with an optional note on
  what went wrong) or Not Now, which keeps the question under Messages from Alloy. Asked once per game and engine/graphics setup; off in Settings. Answers send only the
  game's name, the answer and the note to `server/feedback` (Cloudflare Worker + D1), queued while offline
  (tested against the Worker run locally; **unverified** on Cloudflare)
- Local artwork detection (cover/header/icon images in the game folder) or a user-chosen image
- Banner, logo and box art looked up once on Steam's store by the game's name when none is on the Mac (only the name
  is sent; off in Settings). Verified for Cyberpunk 2077 and Risk of Rain 2
- Removing a game, or a game whose folder is gone, offers to move its environment to the Trash too (saves backed up
  first); a folder on a disk that isn't plugged in doesn't count
- Games installed in Steam or the Epic Games Launcher join the library and start through the store (manifest parsing tested;
  **unverified** with a signed-in store)

### Environments
- Wine runtime discovery: Gcenx `Wine *.app` bundles in /Applications and ~/Applications, Homebrew, GPTK, custom folders
- Detection of runtime architecture (Mach-O), Rosetta requirement, MoltenVK and D3DMetal presence
- Environments are set up (`wineboot --init`, verified with Wine 11.20: 22 s) when a game first starts in them; the
  Environments page only lists environments and engines. Trash (recoverable)
- A newer engine build offers to delete the older ones it replaces, moving their environments onto the new build
- Switching a game's graphics path on its page moves it to an engine that has it, or adds D3DMetal from the user's GPTK first
- DXVK-macOS DLL install into a prefix, with backup and restore (file logic tested; rendering **unverified**)
- "Stop all programs" via `wineserver -k` (verified in the integration test)

### Launcher
- `Process`-based launch with argument vector, working directory set to the exe folder, merged environment, inherited `DYLD_*` stripped (games can't set them; only Alloy's Metal guard for D3DMetal is added)
- Live stdout/stderr capture, per-run log file, exit codes, stop (SIGTERM → SIGKILL), restart
- Confirmation before first run and after the file changes; never runs with administrator privileges

### Graphics
- Capability matrix per runtime; the UI only offers usable backends
- Applies only options the runtime supports: `WINE_D3D_CONFIG` renderer, DXVK overrides, frame limit and state cache, Metal HUD, `ROSETTA_ADVERTISE_AVX`, esync/msync, `-dx11`
- Graphics backend reported as **requested** until log evidence confirms it
- Metal guard for D3DMetal games (`helpers/metal-guard`): Apple's GPU driver crashes when a concurrent compute encoder
  gets a resource list with an empty entry (`useResources:count:usage:` reads 0x48 into it), which ended Cyberpunk 2077
  with ray tracing on D3DMetal about six minutes in, every time. The guard leaves such entries out and logs it. Shown with
  a Metal test program (crash without, 200 of 200 runs with, Rosetta and native; `helpers/metal-guard/check.sh`).
  In Cyberpunk 2077 with ray tracing (GPTK 3.0, M4, 2026-11-27, one run): the guard left out one empty entry at 2 min
  and the game ran 10.6 minutes until quit. `ALLOY_METAL_GUARD=0` in a game's variables turns it off
- Games that load DLSS through NVIDIA Streamline (`sl.interposer.dll`, e.g. Cyberpunk 2077 2.x) are not offered DLSS → MetalFX or D3DMetal frame generation: Streamline only loads NVIDIA-signed DLSS cores and Apple's is signed by Apple, so the game hides DLSS. The game page says so and points to its FSR/XeSS settings

### Diagnostics
- Signatures: missing DLL (with VC++/DirectX/.NET advice), Rosetta missing, broken runtime, bad path, Vulkan unavailable, DX12/feature-level failure, crash, anti-cheat, wineserver mismatch, prefix ownership, non-zero exit
- Pre-flight checks (runtime, executable, prefix)
- Redacted Markdown report export (home path, password/token-style values)
- After a check, "Send these details to Alloy?" sends the redacted report to support only when clicked, with Email
  Instead as a fallback (Worker route tested locally; **unverified** on Cloudflare)
- A game that fails to open three times in a row suggests sending the report

### Stores
- Every supported store shows on the Games page with its logo (Simple Icons outlines, CC0): in its colours once
  installed, greyed out with a click to install until then
- Add Another Store installs any store or launcher from its installer file or an https download link, into its own
  environment, after a warning about trusting the source (download checked to be a Windows installer; flow
  **unverified** with a real third-party store)
- A store's page shows its sign-in status and the games installed with it (a custom store: games in its
  environment), without the per-game graphics, scrolling and controller settings

### Messages from Alloy
- One question at a time along the bottom of the window. Not Now keeps it, and unanswered game questions, under the
  Messages button next to Ready until answered; kept across restarts and dropped once what they ask about is gone

### Smoothness
- Steam's overlay is left out of games by default (`gameoverlayrenderer` disabled); a setting turns it back on
- Steam already running in the environment is found by its process, so a game starts directly rather than through
  `steam.exe` (**unverified** in a game session)
- MoltenVK logs errors only unless the log detail is Verbose; the library banner stops cycling while a game runs

### Usage count
- Once a day, an anonymous "opened" count (version and whether it's the first time that day, week, month or ever; no ID)
  for the admin page's user totals; off in Settings

### Performance
- Frame-time statistics: average FPS, 1% lows, p99, median, standard deviation, over-budget ratio, hitch count
- CSV import (PresentMon `MsBetweenPresents`, MangoHud `frametime`, single column)
- Benchmark history per game, with quality score, in-game settings, crashes and visual artefacts
- Preset-aware recommendation (High Quality / Quality + Performance / High FPS) that never picks crashed or broken runs and keeps higher quality when the gain is under 5%
- Quality-first tuning order (compatibility → shader stutter → effects → shadows → … → render scale → textures)

## Planned

1. Automatic frame-time capture (Metal HUD log parsing) instead of CSV import
2. Unreal Engine `GameUserSettings.ini` editor that applies presets, with backup and restore
3. Extracting icons from `.exe` resources for artwork
4. DirectX 9 redistributable (d3dx9) installer for older games, from Microsoft's package
5. Evaluate KosmicKrisp (Mesa Vulkan-on-Metal) as a path to upstream DXVK
