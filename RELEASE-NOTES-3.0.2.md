# Alloy 3.0.2

Thank you for testing Alloy's new engine. This update is built from about 800 of your reports: controllers work in games, your games can live on an external SSD, Alloy shows you the game's own error message, DLSS Frame Generation is fixed, and there is a long list of other fixes.

## Thank you
- The first time Alloy 3.0.2 opens, everyone who used Alloy before sees a thank-you. Alloy 3.0 came with a brand-new engine, you were the first to play on it, and this update is built from the reports you sent. Every one of them was read. Alloy wouldn't be possible without you.
- The same screen has a button to the Alloy notice board on flake.co.in, where the fixes are listed.
- It asks whether you'll try Alloy's engine again. If you moved games to D3DMetal, it lists them, ticked, and one button puts the ones you keep ticked back on Alloy's engine. Nothing changes unless you press it.
- A game you switch this way shows **Switch Back** at the top of its Graphics settings, so its old engine is one click away at any time. If it fails twice on Alloy's engine, Alloy offers D3DMetal again, as before.
- After you play, answering "Did the game work well?" is what tells us how it went.

## Send advanced diagnostics (new, off unless you turn it on)
- Settings → Game reports has a new switch for tracking down hard problems. It is off, and it can't be turned on by accident: Alloy first shows a warning, how it works and exactly what it sends, the Turn On button stays disabled until you tick that you have read it, Return and Escape both keep it off, and nothing changes until you save the settings.
- With it on, a report you send also carries the complete logs of the game's recent runs, the names and sizes of the files in the game's folder (never what is in them) and the end of any log or crash file the game wrote there, every Alloy setting for the game and for Alloy, the Windows settings of the game's environment, and your Mac's memory and display.
- Diagnostics then gets **Run Once With Checks**: Alloy starts the game once with Apple's graphics checks and extra error logging, and sends the report when you quit the game.
- Your home folder's path, your account name and anything that looks like a password or token are removed first, as from every report. Only the game's folder, its environment and Alloy's Logs folder are read. Preview shows what would be sent. The terms and the privacy page describe it; because it is off unless you turn it on, the terms keep their version number.

## Controllers
- PlayStation, Switch Pro and other controllers now reach games as Xbox controllers, which is what most Windows games look for. Before, they reached Windows only as a raw device: Steam could read them, but games such as Tetris Effect and Dark Souls III couldn't.
- This is in engine 3.0.2. Alloy offers it the next time you press Play.

## DirectX 12 (engine 3.0.2)
- macOS 14: DirectX 12 on Alloy's engine needs macOS 15 or later, and on macOS 14 a DirectX 12 game closed the moment it started (Elden Ring). Alloy now leaves the engine's DirectX 12 out on macOS 14, so a game that also has DirectX 11 uses that, and a game that only has DirectX 12 is told why and what to do (update macOS, or add Apple's D3DMetal). Alloy also no longer picks the engine for DirectX 12 there. DirectX 10 and 11 games on macOS 14 are not affected.
- DirectX 12 shaders that use Shader Model 6.6 features are now converted. Alloy's engine couldn't convert them before, which is what left The Witcher 3's DirectX 12 version on a black screen. Checked with test shaders, not in the game yet. The engine still tells games it supports Shader Model 6.0, so a game that asks for 6.6 before it starts (Ghost of Tsushima) still needs D3DMetal.
- Hogwarts Legacy and other DirectX 12 games that closed at start on M1 and M2 Macs with Metal's "mesh shader pipelines in indirect command buffers" error: the engine no longer asks those Macs for what they can't do. Not run on an M1 or M2 yet (we don't have one); on our M4 the game runs as before.
- Fixes for Marvel's Spider-Man Remastered (a buffer larger than Metal allows) and Red Dead Redemption 2 (questions it asks the graphics card). These two are not tested in the games yet.
- A DirectX 12 game starts on Alloy's own engine, also when you have added D3DMetal. DirectX 12 on Alloy's engine is still experimental: if a game doesn't run well on it, switch the game to D3DMetal under Graphics on its page, and tell us which game it was. Alloy also offers D3DMetal itself when a game fails twice or you answer that it didn't work well. On macOS 14, where the engine has no DirectX 12, a DirectX 12-only game starts on D3DMetal when you have it.

## DLSS Frame Generation (engine 3.0.2)
- On Alloy's engine a DirectX 12 game's own DLSS Frame Generation setting works: turn it on in the game, and Alloy makes the frames in between from the game's depth and motion data. It works whether or not **DLSS upscaling** is on for the game in Alloy.
- With it on, a game's own FPS counter could read 0 (Cyberpunk 2077's benchmark). The game asks the engine how many frames were shown twice per frame, and only the first question got the count. Every question now gets the same answer.
- The made frame and the game's own frame are now evenly spaced. Before, with VSync off in the game's menu (where most games start), the made frame stayed on screen for one refresh and the game's own for the rest, which looks like judder. For the shortest delay instead, choose **Low delay** in Alloy, or Reflex "On + Boost" in the game.

## Sound (engine 3.0.2)
- Windows Media Audio: games that keep sound as WMA or xWMA played it as silence, because the engine had no decoder for it (Fallout 4's radio and voices). The engine now decodes WMA 1 and 2. The decoder is FFmpeg's, built with only those two formats (LGPL). Tested with our own programs, where the decoded sound matches what Windows' own decoder produces. Not tested in Fallout 4: we don't have it. WMA Pro and WMA Lossless are not included.
- AAC sound that a program describes only by its sample rate and channel count now plays. The engine also no longer writes "Need codec_data for raw AAC" into every game's log; that line never meant a problem with your game.

## Online games (engine 3.0.2)
- Windows programs that ask for a received packet's priority and hop count now get them on macOS. Valve's networking asks for both. Checked with a test program. We have not shown that this fixes the freeze when joining a game in Team Fortress 2 or while a map loads in Left 4 Dead 2: both are still open.

## When a game won't start
- A game on an external drive that isn't connected is said as that ("The drive isn't connected"), and a drive macOS keeps Alloy out of comes with where to allow it. Before, both read "moved, renamed or deleted".
- An Epic game added by its own program (for example from a CrossOver bottle) is said to need the Epic Games Launcher before it starts, like Steam, Ubisoft and Battle.net games.
- "Wine Mono is not installed" (Batman: Arkham City GOTY) now comes with a button, **Install .NET**, which adds Wine Mono to the game's environment.
- A DirectX 12 game set to Compatibility mode on Alloy's engine is offered **Turn Off Compatibility Mode** when you press Play, instead of being told to add D3DMetal (macOS 15 and later).
- Pressing Play on a DirectX 12 game while another question was on screen (such as "Did the game work well?") could seem to do nothing. Play's question now shows at once, in front.
- A game or launcher built on modern .NET (6 and later) that stopped at once with "You must install .NET Desktop Runtime" now gets a finding with a button, Install Microsoft .NET Desktop Runtime. After your OK, Alloy downloads the version the program asked for from Microsoft (about 60 MB, checked against the SHA-512 Microsoft publishes) and installs it beside the .NET already in the environment.
- D3DMetal that can't load ("Failed to dlopen D3DMetal") is now said plainly, with a button that puts the game back on Alloy's engine. When the D3DMetal you added is built for a newer macOS than your Mac's, Alloy says so.
- When the engine on your Mac has lost some of its own files (Steam stopping at "PSAPI.DLL not found" even after reinstalling Steam), Alloy now says the engine needs installing again instead of offering to repair the environment, which could not help.
- A launcher that needs Microsoft Edge WebView2 is named as that, instead of closing with no explanation.
- Alloy now shows the game's own error message. When a game puts up a box such as "No compatible graphics device found" or "DirectX 12 is not supported on your system", Alloy shows those words on the game's page and in reports, with the fix that fits (D3DMetal, DirectX 11, Steam, Visual C++).
- An environment whose first setup was interrupted is repaired by itself before the game starts. Before, such an environment was missing Windows files and every game in it failed with "Library … not found" or exit code 53 (BeamNG.drive). There is also a **Repair This Environment** button.
- **Stop** ends the whole game, and only the game. Before, for games that start through a small starter program (every Unreal Engine game), Stop ended only the starter and the game kept running. And for a game Steam had started, Stop closed Steam and everything else in that environment with it; now Steam and your other games stay open (press Stop again to close Steam too).
- A game that crashed after its starter program had exited is no longer reported as "Exited normally (code 0)". It ends as "Closed", and a crash in its log now counts as one, so "keeps crashing", the DLSS safety switch and the D3DMetal offer work for these games too.
- The check for an interrupted setup now looks for the last thing Windows setup does, so an environment stopped just before the end is repaired too. Such an environment had every file but no controller services and only half of its 32-bit settings.
- A game or environment on a drive that isn't connected says "Connect the drive" at once, instead of failing a minute later.
- A problem setting up video playback no longer stops every game in that environment from starting.
- Reports sent while a game is still running include what Alloy found in its log. Before, they said "Findings: None".

## Adding games
- Installing from a setup file never adds one of the setup's own temporary helpers as the game any more (a web installer that stopped half way left "7za.exe" from its temporary folder in the library).
- A game that comes with an OpenGL program and a Vulkan one (DOOM: DOOMx64.exe and DOOMx64vk.exe) is added with the Vulkan one, because macOS stops at OpenGL 4.1.
- A game added by its program is named after the game, not after the folder the program is in ("x64_dx12", "Win64", "PC Games"), and Alloy uses the game's whole folder, so it sees the game's DLSS files and anti-cheat.
- Picking a setup program offers **Install It Instead**. Picking a Steam game's program offers **Use Steam in Alloy…**, because most Steam games close within seconds without Steam.
- A DirectX 12 program with a DirectX 11 version beside it (The Witcher 3) and a 32-bit starter with the 64-bit game below it (BeamNG.drive) are offered the right program with one click.
- Unity's crash handler is never picked as the game (it was, for games whose name comes after "Unity" in the alphabet).
- Anti-cheat is shown before the first start for Steam and Epic games too, and Alloy recognises EA anticheat, GameGuard, XIGNCODE3 and ACE.

## Settings
- The **DLSS** switch on a game's page is now called **DLSS upscaling**, because that is all it controls. For games that reach DLSS through NVIDIA's Streamline (Cyberpunk 2077), its note said the game wouldn't offer DLSS Frame Generation. On Alloy's engine it does, and the note now says so.
- The Settings page follows changes made elsewhere in Alloy. Before, Save could light up by itself, and saving put older values back.
- Launch arguments and environment variables typed on a game's page but not saved yet are no longer lost when you change a graphics control above them.
- Raise video memory: the button applies exactly the size it names, never a step further.
- While you have unsaved changes, a bar with **Revert** and **Save Settings** stays at the top of the page, so a change near the top is no longer easy to leave unsaved.
- **Keep the mouse inside full-screen games** (on by default). With a second display connected, the pointer could slide off a full-screen game onto the other display in the middle of play, in games that don't hold the pointer themselves (reported in Fallout 4). Alloy now tells its engine to hold the pointer on the game's display while the game is in front. Command-Tab still lets it go. The Game Porting Toolkit's own engine doesn't have this.

## Games on an external SSD
- Settings → Locations → Environment storage → Change… now moves your environments to the folder you pick, along with the games Steam or Epic installed in them and your save backups. Before, it only pointed Alloy at the new folder, and existing games disappeared from Alloy.
- Alloy checks the drive first: enough free space, and a Mac format (APFS or Mac OS Extended, not ExFAT or a Windows drive). It copies everything, checks the copy, then removes the files from your Mac. If anything goes wrong, nothing changes.
- Keep the drive connected while you play. If it isn't, Alloy says so.

## Steam
- When a Steam, Epic, GOG or EA install fails, Alloy keeps the installer's own output in the Logs folder and says which file it is.
- When Steam is asked to start a game and none appears within a minute, the game's page says **Steam may be waiting for you**: Steam may be showing a question in its own window, sometimes behind Alloy's. The note goes once the game appears.
- Alloy starts more Steam games itself, with the game's own settings. Games Steam lists under its ordinary branch (Half-Life 2) or with a folder to start in (Portal and other Source games, Warframe) were left to Steam before, which started them without the game's graphics settings and left Alloy with no log. When Alloy does leave a game to Steam, the log now says why.
- Games in any of Steam's library folders show up in Alloy, including one on an external drive. Before, Alloy only looked in Steam's own folder.
- Already have Steam games in CrossOver? Add Game → Install from Steam, Epic or Another Store → **Find Steam Games in CrossOver** lets Steam in Alloy use them without downloading them again. Alloy only reads CrossOver's folders.
- Steam games from another Wine app (NotProton, Whisky and others) work the same way: click **Choose a Folder…** in that window and pick the app's bottle or Steam folder.
- When Steam is already open and **Steam overlay in games** is off (the default), Alloy starts the game itself and gives it the same Steam details Steam would.
- A Steam game whose files were copied out of Steam is recognised as needing Steam, instead of closing with no explanation.
- Starting a Steam game's own program without Steam gives a warning on its page, and "Probably needs Steam running" when it closes straight away.
- Starting a game while Steam is open no longer fails on some Macs (macOS 14.0) because of a sync setting mismatch.
- With **Steam overlay in games** on, Steam starts your Steam games itself, so the overlay, in-game stores and Steam's controller settings work. Before, the setting had no effect on games started from Alloy. Hogwarts Legacy (DirectX 12) stayed on a black screen with the overlay, so on Alloy's engine Alloy now uses Steam's own switch to keep the overlay out of DirectX 12 games; DirectX 9, 10 and 11 games get it. The setting stays off unless you turn it on.
- Steam's **"Unexpected Transport Error"** when installing or opening Steam: if an earlier attempt was interrupted while Alloy was setting up the Steam environment, the next attempt installed Steam into a half-made Windows. There is no network service there, so Steam's web helper can't connect to Steam. Alloy now finishes the environment before it installs a store into it, and before Steam starts. Diagnostics names the error and offers **Repair This Environment**.
- **Steam updating itself** no longer looks stuck. A new Steam installs two updates in a row before its sign-in window (585 MB in all on 17 December), and every Steam got another large one on 16 December. Alloy now shows how far Steam's download is on Steam's page and on its games' pages, and says how much to expect before you install Steam. Pressing Play while Steam updates waits for the update; before, Alloy gave Steam 90 seconds and then started the game beside a Steam that was still downloading, which can't work. A Steam that is updating also keeps its normal priority while a game runs. If Steam loses its connection during its update, Alloy says so and doesn't start the game.
- Steam restarting itself is no longer counted as your game crashing ("closed with an error (code 42)").
- Steam helpers left running after Steam quit are cleared before every start of Steam. Before, they could stop Steam, or a game Steam starts, from opening until the Mac was restarted.
- A game Steam starts is followed until it really closes. Before, Alloy could say "Exited" while the game was still on screen.
- Steam's 64-bit way of starting a game is preferred over a 32-bit one.

## Mods
- A mod loader in the game's folder now loads: Cyber Engine Tweaks (version.dll), RED4ext (winmm.dll), BepInEx (winhttp.dll) and ASI loaders (dinput8.dll, dsound.dll). Wine used its own copy of these files before, so the mods never ran. Graphics files (dxgi, d3d11, d3d12) stay Alloy's own.

## Epic Games
- Installing the Epic Games Launcher no longer says it failed. The newest launcher installs under Program Files, and Alloy only looked in Program Files (x86).
- A cut-off store download is refused instead of being installed.

## GOG Galaxy
- GOG Galaxy's installer no longer stops at once with "GOG Galaxy Web Installer requires .NET Framework to proceed". The installer is a .NET program, and a new environment has no .NET. Alloy now downloads Wine Mono (86 MB, from WineHQ, checked against the checksum the engine pins) and adds it before the installer starts, and keeps following the installer after its first small program hands over to the real one. GOG Galaxy is still marked Experimental.

## EA app
- The EA app's installer no longer sits on its logo with an empty bar. It draws its window with Windows' HTML component, which Alloy's engine doesn't include, and Wine's own offer to download it is a small box that is easy to miss. Alloy now downloads that component (Wine Gecko, 55 MB, from WineHQ, checked against the checksum the engine pins) and adds it before the installer starts. The EA app is still marked Experimental.

## Older games
- DirectDraw games such as Red Alert 2 that showed a black screen now run through cnc-ddraw (MIT licence), also when Steam or Epic starts them. The game page has a DirectDraw switch.
- A game added through its launcher (SWAT 4's GameLauncher.exe) offers **Start the Game's Own Program**.
- The Witcher 3 skips CD Projekt's launcher, which crashes under Wine.

## Fixes
- Alloy's window opens at once when your games are on an external drive. Before, it waited behind macOS's question about the drive.
- Pressing Play no longer pauses Alloy while it measures a large game's folder.
- Cancel on the Use D3DMetal question is final: the game no longer switches to D3DMetal later.
- "Delete the environment too?", answered late, no longer removes an environment that a game has started using in the meantime.
- If Alloy's library file is damaged, Alloy says so, keeps a copy of the damaged file and shows it in the Finder. The damaged file is never written over without that copy.
- Frame Generation on D3DMetal with DLSS on: the row says plainly whether anything is adding frames (the game's own DLSS Frame Generation does, when the game has it).
- Vulkan games such as DOOM Eternal are recognised as Vulkan, so Alloy no longer suggests D3DMetal for them.
- Force DirectX 11 no longer stays on when a game moves to D3DMetal (Expedition 33, Phantom Blade Zero).
- Games on a drive the Mac can only read (a Windows NTFS drive) get a warning before they start.
- A graphics choice on a game's page is saved straight away.
- Dune: Spice Wars is recognised as DirectX. Programs that need Microsoft's .NET Framework are offered it.
- Ubisoft games started without Ubisoft Connect get a clear note.
- Battle.net games started without Battle.net (Diablo IV from a CrossOver bottle) get a clear note too.
- Games without DLSS are no longer told the Mac has an NVIDIA graphics card. Some games crashed because of it (Persona 5 Royal).
- Baldur's Gate 3 and other Vulkan games that come with a DirectX 11 program are offered that program, which runs on Alloy's engine.
- Unreal games that offer DirectX 12 start on DirectX 11 when Steam or Epic adds them, as they already did when you added them yourself. Only games that have DirectX 11, though: a DirectX 12-only game is left alone, and so is Hogwarts Legacy, which we measured on DirectX 12. If a game still refuses DirectX 11, **Let the Game Choose DirectX** turns it off with one click.
- A game is told the Mac has an NVIDIA card only once Alloy has found DLSS in its files. Before, games Alloy hadn't looked at yet were told so too (Fallout 4).
- Vulkan games that come with DLSS files (Enshrouded) are no longer taken for DirectX 12 games and sent from engine to engine.
- Unreal games are recognised when their folder is Binaries/Win64 (Sherlock Holmes Awakened), and when the engine sits behind a launcher in the game's folder (Marvel Rivals). Force DirectX 11 is then no longer used on the launcher, which can't pass it on.
- Older games started through Steam are no longer mistaken for DirectX 12 games, so Alloy doesn't offer D3DMetal to 32-bit games it can't run (Age of Mythology EE).

## Diagnostics
- When Alloy Frame Generation pauses itself, the game's page says so, with how often and why. Before, that was only a line in the log.
- A report no longer says "D3DMetal confirmed active" because of the line that says D3DMetal failed to load.
- Suggestions in a report go through the same redaction as the rest, so no folder name from your Mac can appear there.
- After a DirectX 12 crash on Alloy's engine, Alloy offers D3DMetal, or Use DirectX 11 for Unreal Engine games, instead of options that change nothing.
- Source 2 games (Deadlock, CS2) no longer get a false "ran out of memory" message.
- Reports attach an Unreal game's own log instead of its crash reporter's, and say "DirectX 12" only when the game really used it.
- Reports include an Unreal Engine game's own crash message, say which graphics the logged run used, and leave out repeated log lines so the first error stays visible.
- A DirectX 11 or 12 game that stops responding for 90 seconds is called stuck, with a button to stop everything.
- Steam's own helper tools no longer show up as a missing DLL.
- New findings: a DirectX 12 feature Alloy's engine doesn't have yet, graphics errors from Metal, a Steam game that quits within seconds because Steam isn't running, and the Xbox / Microsoft Store version of a game (it needs Microsoft's Gaming Runtime, which only Windows has).
- Alloy reads a game's files again when a DLL beside its program changes, so a game update that adds DLSS or changes its renderer is picked up. Before, only a changed program was noticed.
- A launcher whose window stays empty because it draws from a separate process (STAR WARS: The Old Republic) gets a one-click fix: **Start It with --in-process-gpu**.
- When a game freezes on a stuck lock, the report you choose to send includes where the two stuck threads were waiting (Need for Speed Heat). Before, that stayed in a file on your Mac.

## Tested
- Sound: a program of ours plays WMA made by Microsoft's encoder through XAudio2, the way games do, and the decoded sound matches Windows' own decoder's output. For AAC, two test tones were decoded and measured. Neither is tested in a game.
- Online games: a test program received both values on the new engine. Team Fortress 2 and Left 4 Dead 2 were not run: we don't have them installed.
- The newest app fixes (Play's question, the Settings page, launch arguments, video memory, folder sizes, Delete the environment, Cancel on D3DMetal, the damaged library file, the Frame Generation row and note, Compatibility mode, installer output, Wine Mono, Steam waiting) are covered by automated tests. They have not each been clicked through in the running app.
- macOS 14 and DirectX 12: checked that Wine leaves the engine's DirectX 12 out with Alloy's switch and loads it without, on macOS 27. Not run on a Mac with macOS 14: we don't have one.
- .NET Desktop Runtime: .NET 9 installed through Alloy in a test environment (58 MB from Microsoft, 41 seconds, checksum matched). A small test program and a small window program then ran on it. The other versions use the same steps and were not each installed. ESCAPEAWAY! itself was not run: we don't have it.
- DOOM's Vulkan program, the D3DMetal and WebView2 messages and the engine-files message are covered by tests on the lines players sent, not by running those games.
- Controllers: a wired Xbox 360 controller and a USB Xbox Series controller on engine 3.0.2's controller files: every button, both triggers and both sticks reached games' XInput. A PlayStation controller hasn't been tested yet.
- External SSD: 3 environments (6.27 GB) moved in a test copy, and the Epic Games Launcher then started from the new place.
- Engine 3.0.2 on a 14-inch MacBook Pro with M4: Hogwarts Legacy (DirectX 12, frame generation and HDR) from the title screen into play for 7 minutes; Hello Neighbor (DirectX 11); Cyberpunk 2077 (DirectX 12) through its intro to the title screen; Risk of Rain 2 (DirectX 11) into its opening scene. All drew correctly with no new engine errors. Risk of Rain 2 and SILENT HILL f were also run on the previous engine files to compare: they behave the same on both. The package was unpacked and checked file by file.
- Stop: Hello Neighbor ended with one click; Risk of Rain 2 and its helper program ended with nothing left running. Environment repair: a test environment with its 32-bit files removed was completed and a 32-bit program then ran. The game's own message: shown for a test program's error box. "Closed" for a game behind a starter: seen in a real run.
- Interrupted setup: four test environments stopped at 12, 24, 36 and 44 seconds of a 49-second setup were all recognised (the old check missed the last one), and a healthy one and seven existing ones were not. In the one stopped at 24 seconds, Windows programs found no network adapters at all; after Alloy's repair they did, and its settings matched a complete environment's. Steam itself couldn't be installed on our network that day, so the error box itself was not reproduced.
- EA app: without Wine Gecko the installer showed no text for 85 seconds; with it, started through Alloy's install from scratch, it reached its first page ("Let's go") within two minutes. We stopped there: the rest of the install and signing in are not tested.
- Steam's first start, in a new environment through Alloy's own install, with Steam's client of 16 December: first update 328 MB, second 257 MB, then the sign-in window (30 minutes at 0.5 MB a second). The connection dropped once on the way: Steam showed "Steam needs to be online to update" and closed, and the next start downloaded that 106 MB file again from the beginning. Alloy's new reading of Steam's update was checked against that run's log at 15 moments. The waiting Play button and the notice on the page were not watched in the app during a real update.
- GOG Galaxy: in a new environment the installer showed "requires .NET Framework to proceed" and nothing else; with Wine Mono added the same installer started downloading GOG Galaxy (327 MB). We stopped it there: the rest of the install and signing in are not tested.
- Keep the mouse inside full-screen games: the setting reaches the environment (checked in a test one), and the engine's source shows what it does. It is not tested with two displays: our Mac has one.
- DLSS Frame Generation: Cyberpunk 2077's benchmark on a 14-inch MacBook Pro with M4, FSR 3 upscaling with the game's DLSS Frame Generation on. The game's counter read 56 to 77 through the whole run with the new engine file, and 0 before. Even spacing was seen in the Metal HUD's frame-interval graph on a test build. The benchmark scored 68.3 FPS before and after the change on the same settings. The blurred copy behind Cyberpunk's own interface text is the game's look: it is the same on D3DMetal. Not tested in other games with DLSS Frame Generation.
- The thank-you screen, trying Alloy's engine again and switching back, the advanced diagnostics switch with its warning, and a checked test run were all clicked through in a test build on a 14-inch MacBook Pro with M4. The checked run was Hello Neighbor (DirectX 11): about 100 FPS with Apple's graphics checks on, and its report (634,000 characters) arrived at a test copy of the service with no home folder path or account name in it. The engine switch was tried with test data, not with a game that had really been moved to D3DMetal.
- Mod loaders: checked with a stand-in version.dll of our own on engine 3.0.2: ignored before, loaded now, with Wine's own file still answering behind it. Not tested with Cyber Engine Tweaks or any real mod.
- More Steam games started by Alloy, the drive messages and the Epic note are covered by tests on Steam's own game list from our Mac and on the reports players sent, not by running those games. The window opening while macOS asks about a drive has not been seen on screen yet.
- Not tested, because we don't have the games: The Witcher 3 on DirectX 12, BeamNG.drive, Enshrouded, Fallout 4, Marvel's Spider-Man Remastered, Red Dead Redemption 2, Red Alert 2 (cnc-ddraw was tested with our own DirectDraw program), SWAT 4, Dune: Spice Wars, STAR WARS: The Old Republic, Marvel Rivals, Persona 5 Royal, Baldur's Gate 3, DOOM and DOOM Eternal. Not tested on an M1 or M2 Mac, on macOS 14, or with a Steam library on a real external drive.
- Not tested, because Steam couldn't sign in on our network on the day: the Steam overlay switch for DirectX 12 games, the overlay in a DirectX 9 or 11 game, and Stop leaving Steam open. The switch is Steam's own (it is in Steam's overlay file); the parts of Stop that find and end a game's programs were tested without Steam.
- SILENT HILL f closes by itself within a minute when started with -dx11 on our Mac, on the old and the new engine alike. We don't know why yet.

## Get it
Alloy 3.0 and 3.0.1 install this update by themselves when you quit (or click **Restart Now**). The next time you press Play, Alloy offers engine 3.0.2 (243 MB) and moves your games to it, with their saves and settings. Or download Alloy from [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-3.0.2.zip` · 6.2 MB · Apple silicon and Intel, macOS 14+\
SHA-256 `3cf33cc39b996a9cbddbd72a34bf9604c7d9d6e66ed1f4b029079603f5dafe05`

Engine `alloy-dxmt-dx12-3.0.2-cx26.3-4.tar.xz` · 243 MB\
SHA-256 `36a9d19f28898f2453906c37174fdb542c76e446319f4387da46fe54095e2cbb`

505 tests pass. Free and open source under GPL-3.0.
