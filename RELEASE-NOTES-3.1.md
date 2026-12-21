# Alloy 3.1

Thank you for every report, "didn't work" answer, email and GitHub issue since 3.0.2. Alloy 3.1 is built from them: all seven stores install and open to their sign-in page, PlayStation controllers reach games, there is a long list of DirectX 11 and 12 fixes, WebM and Windows Media videos play, games and Alloy's engine can live on another drive, games get their own app in Applications, and you can now write to us from Messages.

Alloy 3.1 is the first version notarized by Apple: it opens like any Mac app, without the "can't be opened" warning or a trip to Privacy & Security.

Alloy 3.1 needs Alloy's new engine, Alloy Game Engine DirectX 1–12 3.1. Alloy offers it with one click and moves your games to it, with their saves and settings.

**All fixes below are likely fixed unless it says they were tested.** Most were checked with our own test programs, because we don't have every game, launcher or device. What we tried ourselves is listed under Tested at the end. If something still gives you trouble, tell us in Messages.

## Games

- Hogwarts Legacy could crash or freeze entering Hogsmeade with "divide by zero" on DirectX 12. Unreal asks how much memory a small texture needs, and the engine answered "invalid" for sizes Windows accepts. The same stopped Automation and Taxi Life. Hogwarts loads a save and plays in the castle on the new engine; Hogsmeade itself not reached yet.
- Satisfactory stopped at start on DirectX 12. The engine now offers the highest resource binding tier and much larger descriptor heaps, as Windows graphics cards do.
- Final Fantasy VII Rebirth stopped at start making a mesh-shader command signature. The engine now makes it.
- Ghost of Tsushima and 007 First Light refused to start because the engine said Shader Model 6.0. Games that ask for 6.6 now get it; every other game stays on 6.0, so its shaders and cache stay as they were.
- Marvel's Spider-Man 2 and Ghost of Tsushima ended at start with c0000409. Wine now sets up what Windows has ready for a game's Windows Runtime calls.
- Microsoft Flight Simulator 2024 said "Shader Model 6.7 is not supported". It now gets 6.7, and the message offers **Use Shader Model 6.7**. Whether the game gets further is not known yet.
- Uncharted: Legacy of Thieves said it needs feature level 12_0. The engine now answers up to 12_1. Games that said "DirectX 12 not supported" or "GPU not detected" (Resident Evil 4, eFootball, Marvel Rivals, S.T.A.L.K.E.R. 2) may have hit the same.
- Age of Mythology: Retold's "Shader model too low" gets Shader Model 6.6.
- Diablo IV compares two IDs of the graphics card and stops when they differ. They now match, in 64-bit and 32-bit games.
- Devil May Cry 5 had parts missing on DirectX 12, and closed when you previewed a skill's animation (its videos are Windows Media). Both are fixed in the engine.
- The Witcher 3 on DirectX 12: the shader parts and the stream output its logs showed are now handled.
- The Forza Horizon 2 recompilation stopped with "cannot open heaps over existing memory". The engine now does this as Windows does.
- Timberborn showed a black screen with music. Unity games that have DirectX 11 and 12 now start on DirectX 11, and **Force DirectX 11** now covers Unity games. Already added Timberborn: turn on Force DirectX 11 on its page.
- Elden Ring closed at start on macOS 14. Part of the engine was built for a newer macOS.
- Gothic 1 Remake and STAR WARS Zero Company: when a game says it has no DirectX 11, Alloy turns **Use DirectX 11** off by itself and says so. Pressing Play again is enough.
- Sekiro and Dark Souls III crashed on opening Graphics settings on displays macOS drives in 10-bit colour: the game was given no resolutions at all.
- Sekiro had graphics missing, and so may have Age of Mythology EE: the engine refused layouts it should have made.
- Age of Empires II DE: menu and victory text cut in half.
- Arctic Drive, PUKEY GODDESS SHOT TRICK and Citystate Metropolis had things missing on screen.
- Risk of Rain 2: 8 broken drawing setups at start are now none, and its main menu draws in full (tested).
- City Car Driving never built its menus, then ran at 1 FPS.
- Kerbal Space Program: mod windows with blank text. Unity looks for fonts in C:\Windows\Fonts, which was empty. Alloy now links the Mac's own copies of the core Windows fonts there.
- OpenGL games that couldn't make their graphics context now can: Pokémon Z, Allumeria, Battle Brothers, Dune: Spice Wars.
- GTA San Andreas said "can't find 800x600": the first start in a new environment saw only the Mac's own screen sizes. 640×480, 800×600 and 1024×768 are now there from the first start.
- Deadlock froze for good on opening Settings: it asks for the microphone, and macOS stopped the request instead of asking you. Left 4 Dead 2 and Team Fortress 2 freezing when joining an online game is likely the same.
- BeamNG.drive: Metal's compiler failed thousands of times because a cache folder was missing. The engine makes the folder and tries again.
- VOIN asked for Visual C++ at every start. Microsoft's own Visual C++ runtime is now used whenever a store or game installer put a newer one in the environment.
- Baldur's Gate 3 closed while preparing shaders on macOS 27: the game's page explains why and offers its DirectX 11 program.
- StarRupture: **Use DirectX 11** never reached games Steam starts. It does now.
- Counter-Strike 2 "VAC was unable to verify": games with Valve Anti-Cheat are now started by Steam, as on Windows.
- Mod Organizer 2's "Assertion failed … corruntimehost.c" is explained, with **Install .NET**.
- Returnal, Forza Horizon 5, How to Fish, RV There Yet and Nomad Drive were stopped at start by a file in their folder that only works on Windows. Alloy names the file and turns the new switch **Load mod files from the game's folder** off for that game, so the next start works. Monkey Island Special Edition's crash at start gets the same. Mods keep loading for games that reach their graphics.
- Returnal, Assassin's Creed Black Flag Resynced and Forza Horizon 5 were put on OpenGL. Unreal Engine games now always start on Alloy's engine. A DirectX 12 or Unreal game that ends within a minute in Compatibility mode is told why, with **Use Alloy's Engine**, and **Try Compatibility Mode** is no longer offered to a game that only has DirectX 12.
- Returnal stopped with "Fatal error!" a second after starting. It uses an older version of NVIDIA's Streamline, which Alloy's engine read wrongly. Alloy now turns Streamline off for such games, so they start without DLSS Frame Generation.
- The Witcher 3 stayed open after you quit when Alloy had opened Steam for it. The run now ends when the game closes, Steam stays open, and Play works again.
- A game that closed behind a Steam that Alloy had opened could still show as Running, and Stop did nothing. It now shows as closed.
- When Steam is open but signed out (for example after signing in on another computer), the game page says so and Alloy comes forward, instead of Steam quietly starting the game with its own settings.
- Elden Ring was called "Game" in the library. Entries named after a folder ("Game", "x64", "Binaries") get the game's name. A name you typed is never changed.
- DOOM (2016) already added on its OpenGL program gets "DOOM has a Vulkan version" on its page.
- Rise of the Triad: Ludicrous Edition now starts on Direct3D 11.
- F.E.A.R.: a pointer flashing over the game and a line of desktop at the bottom.
- Absolum and other console-type games that stopped at once.
- Guild Wars 2 and Grim Dawn froze after Command-Tab, and Trailmakers filled its log with GPU errors, when the game's window was hidden.
- A game whose thread runs out of stack now ends with a crash Alloy can show and report, instead of freezing (seen in GTA San Andreas and Diablo II: Resurrected).
- Anno 117, Metaphor: ReFantazio and Final Fantasy XV were left in Compatibility mode and crashed with nothing said. A DirectX 11 or 12 game that crashes in Compatibility mode is now told so, however long it ran and also when Steam started it, with **Use Alloy's Engine**, and Alloy asks once whether to turn Compatibility mode off. Not Now keeps the question under Messages.
- The launchers of Trails of Cold Steel IV and Final Fantasy XIII stopped with "The method or operation is not implemented": Wine's own .NET lacks a part they use. Alloy now says so and offers **Install Microsoft .NET**.
- Minecraft Dungeons II stopped with "Game Runtime is not installed". Alloy now explains that this Microsoft Store / Xbox build needs Microsoft's Gaming Runtime, which Wine doesn't have, and that a Steam, Epic or GOG version may be built differently.
- Invokyr froze at start inside Steam's overlay while starting its sound. When a freeze shows that, Alloy offers **Turn Off Steam Overlay**.

## Stores and launchers

- All seven stores install from the store sheet and open to their own sign-in page: Steam, Epic Games, EA app, Ubisoft Connect, GOG Galaxy, Battle.net and Amazon Games.
- **Amazon Games** is new, marked Experimental. It installs with Wine Mono and signs in. When Amazon's installer opens Amazon itself, Alloy closes that copy and opens Amazon through Alloy, so its sign-in finishes (GOG's "open Galaxy now" too).
- **Steam**: a Steam update in December changed how Steam keeps its game list, and Alloy could no longer read it, so games ran without their own settings. Alloy reads the new form, and a file cut short keeps the games before the cut.
- Steam's update dying at about 232 MB, or Steam stuck at "Update complete, launching Steam" with no window: a Wine fault is fixed. If a program does stop inside Wine, Alloy says so, with **Stop Everything in This Environment**.
- Steam restarting itself after an update is followed to the new copy and ends as "Closed", not "Exited with code 42".
- A game inside Alloy's own Steam that you added a second time by its program gets **Start It Through Steam**.
- Steam shows once in the Dock, not twice.
- **Epic Games**: its new sign-in key couldn't be made under Wine, so the launcher never showed its window. Wine now makes and keeps it.
- Epic Online Services' "Restart and Install" did nothing: it needs .NET. Alloy adds Wine Mono to Epic's environment, new and existing.
- Epic's "restart with new launcher" installs Epic's new launcher, which stays white on a Mac and takes over Epic's links. Alloy now offers to remove it before Epic starts (games are kept). Epic's background Edge updater, which never ends, is turned off in the environment, so Alloy's set-up steps don't wait for it.
- Epic's self-update that stopped with installer error 1603 gets **Install .NET**.
- "The game's picture can't reach its window" is no longer shown for a store's launcher that draws fine.
- Epic's overlay program is never picked as "the game" after installing Epic.
- A store whose app its own update moved is followed. A store whose app is gone shows "Not found: install again", and installing replaces the dead entry.
- Epic running with its window closed had no way back. Running stores now have **Show** next to Stop.
- **EA app**: it installs (Wine Mono first, which fixes "INST-14-1603"), its window draws, Alloy finds it in its version folder, and "couldn't finish installing (39-100E)" after a good install is gone. Still marked Experimental.
- **Ubisoft Connect** shows its window and opens to "Log in to Ubisoft".
- **GOG Galaxy** is found after it installs (it moved to Program Files) and shows its sign-in window.
- **Battle.net**: the window stayed empty on its spinner. It now opens to its sign-in page. Signing in through your web browser now comes back to Battle.net: Alloy asks once to trust Battle.net's own certificate for localbattle.net only, and battlenet:// links open Battle.net in Alloy.
- Stores still open when Alloy quits show as open after Alloy restarts, and Stop closes them.
- Rockstar Games Launcher never showed its window (GTA V and Red Dead Redemption 2 through Steam). A Rockstar game added by its own program says it needs Rockstar's launcher.
- Games you have switched to D3DMetal that start through Direct2D (the Rockstar Games Launcher, Red Dead Redemption 2) no longer stop at start.
- **Start It with --in-process-gpu** is no longer offered for a launcher a store started, where it could not work.
- The Paradox launcher (Cities: Skylines II) closed before the game started.
- An Edge WebView2 installer that never finished (Sol Cesto).
- Store set-up installs Visual C++ before a store's installer, and turns off Battle.net's and GOG's helper programs that don't work under Wine.
- Launchers built on .NET get the setting .NET needs on Apple silicon.
- Alloy's **Install Microsoft .NET** no longer stops at a Wine box while it removes Wine Mono. .NET Framework 4.8 programs run, 64-bit and 32-bit.
- Old installers that copy their own Windows Installer, COM or internet files into Windows no longer break programs in that environment.

## Engine

- Alloy 3.1 comes with a new Alloy Game Engine DirectX 1–12 (3.1). Alloy offers it with one click and moves your games to it, with their saves and settings.
- DirectX 12: mesh and amplification shaders are converted, 64-bit texture atomics (Unreal 5's Nanite) work on M2 and later, and vertex shaders can write stream output. Not yet tried in a game that needs them.
- DirectX 12: copies between depth and colour textures no longer crash, and uploads of a compressed texture's smallest levels stay inside the texture. At Cyberpunk 2077's title screen Metal's own checks went from about 2,000 errors to none.
- DirectX 12: questions about root signature 1.2, formats Metal doesn't have and size questions that could end a game are answered as Windows answers them. Calls the engine doesn't have yet are named in the log.
- DirectX 11: draws Metal refuses are left out instead of drawing with the wrong shaders or losing the rest of their pass; shader inputs a game leaves unwritten read as 0, and inputs written with another type are read as written, as on Windows; a texture's starting data always arrives whole; stream output after a geometry shader draw goes to the right buffer (Kerbal Space Program's log showed this).
- DirectX 11 and 12: border colours Metal doesn't have become the nearest it has, not always white. This may change nothing you can see.
- The engine now tells games the Mac's graphics card is an AMD card, which most Windows games expect. A few games that do better with Apple's name keep it, and games with DLSS on still see NVIDIA. New per-game setting **Graphics card shown to the game** (Automatic, Apple, AMD). Steam-started games now get their own choice too.
- Windows tells games that hardware GPU scheduling is on, which some games check before offering frame generation.
- Games that watch their video memory budget are told when it changes, as on Windows.
- In 3.0.2 a game with several graphics options on could lose all of them without a word when Alloy's settings line grew long. Alloy now passes long settings in a file.
- Folder watches work in Wine, so stores can see downloads and updates finish. Windows' certificate functions are built with GnuTLS.
- Every engine file now runs on macOS 14.
- The engine's licence files and Alloy's Open-Source Licences list now name DXMT's current licence, LGPL 2.1 or later (its older parts stay MIT). They said MIT before. Ogg Vorbis and the folder-watch library are listed too.

## App and UI

- Your own cover and background for any game: More settings › Cover & background, saved at once, with a preview of the library and the game's icon (a picked cover used to need Save Changes, with no message, and the background couldn't be changed).
- New DirectX 9 games, launchers and .NET tools are set up on Alloy's engine, not on another Wine app that happens to be on the Mac.
- After a crash, DLSS → MetalFX is only switched off when it was actually in use.
- Compatibility mode says what it really runs on: Alloy's engine, with WineD3D for DirectX 1–9.
- A thank-you the first time 3.1 opens, for everyone who used Alloy before: if you sent a report or diagnostics, the notice board shows what came of it, and games you moved to another engine can go back to Alloy's engine in one click.
- The thank-you lists the games you moved to another engine and lets you switch each one back to Alloy's engine, which gives the best performance.
- The terms open in a larger window with bigger, easier-to-read text.
- When the engine needs updating, Alloy says so clearly and explains why the update matters. You can still choose later.
- The unread count on Messages sits centred in its badge.
- **Messages with Flake** (new): write to us from Messages, in several conversations. A reply can carry a box with a setting, recommended settings, an update button or a request for diagnostics, which is sent only when you click. Alloy checks for replies every 20 seconds while Messages is open, and never while a game runs. A message from an older Alloy gets a reply that it may already be fixed, with an update button. Flake mostly replies within 10 hours; before 3.1 it took a day or two.
- **Your own engine choice is respected**: when Settings › Engine for new games names an engine, every new game uses it, on the best graphics path that engine has (an OpenGL-only Wine gets WineD3D OpenGL). Left on Best, Alloy still picks the fastest. Running a game on a different engine than its environment was made with is no longer refused: Alloy explains the risk, backs up the saves and moves the environment when you choose Run Anyway. The old message showed an engine's folder; it names the engines now.
- When Alloy was updated but its engine wasn't, Alloy says so when it opens, the toolbar shows **Engine update** in amber, and the question before Play names the older engine.
- **Add to Applications**: a game's own app in Applications that starts it in Alloy, also from Spotlight and the Dock. Opening it while the game runs brings the game forward. The game page's new Shortcut card has **Show in Applications**, and **Icon…** chooses Alloy's badge or the game's plain picture, for one game or all.
- A new shortcut icon shows in Applications and the Dock straight away, without turning **Show in Applications** off and on.
- With Alloy closed, a game opened from its app in Applications starts without Alloy's window. Alloy comes forward only if something needs you: a question, an error, Steam updating or not signed in, or the game not starting. An Alloy you already have open stays as it is.
- **Full resolution** (new, off by default, on Retina displays): games see every pixel of the display instead of the size it looks like.
- A Full resolution choice made in the game's settings is kept when something else saves the game at the same time.
- Graphics settings are in one order: Alloy Frame Generation, DLSS upscaling, Ray tracing (coming soon), Upscaling, Full resolution, Low input delay, Video memory. **Low input delay** is in the main settings now.
- **Shader Model** per game: Automatic, 6.6, 6.7 or 6.0.
- **Games on another drive**: first-time setup asks where games go on a page of its own; Steam's page offers **Install Games on Another Drive…**; a game's page has a Location card with **Move…**; each store's page lists its games with where they are.
- **Game engine on another drive**: Settings › Locations › Game engine. Alloy checks the drive first: Mac format only, and a warning for a hard disk, a network drive or a slow connection. If the drive isn't connected, Alloy says so instead of downloading the engine again.
- After a setup program you added as a game has run, Alloy offers the game it installed.
- The store sheet shows all seven stores plus **Add Another Store**. Store tiles are real buttons, so the keyboard and VoiceOver reach them.
- With only stores in your library, the home banner shows the store you opened last, with Open and Store Page.
- Steam on the home banner is opened, not "played".
- Game logos line up with the text, and a banner's words and logo change together.
- Every store, game and app icon has the macOS icon shape, also in the Dock.
- The game page shows what is known about a game's anti-cheat: "Online play won't work on a Mac" or "Anti-cheat allows Wine". The list is kept inside Alloy.
- Alloy's anti-cheat text is now accurate: Alloy never gets around anti-cheat, kernel anti-cheat needs Windows, and offline modes often still work.
- The Metal HUD names the graphics path the game really started with.
- **D3DMetal** (optional): Setup shows which D3DMetal version you added, and on macOS 15 and later offers Apple's newer D3DMetal 4.0 beta 4 with a link to its download page. D3DMetal 4 uses its own DLSS library. Alloy's engine stays the default.
- Japanese, Chinese and Korean text no longer shows as boxes when a program doesn't name a font (Battle.net's installer). Windows' Asian font names find the Mac's own fonts.
- The performance HUD no longer disappears after Alloy Frame Generation switches itself on and off, and Option-Command-M keeps working.
- The setup sheet fits its window.
- The "Reply from Flake" card is solid, so bright game art no longer shows through its text.
- Games no longer run on another Wine on your Mac without a word when Alloy's engine isn't installed. Alloy asks to install its engine first.
- A game is no longer named "Downloads", "Desktop" or another shared folder.
- After an install, helper programs (monitors, error reporters, overlays) are chosen last. An entry already on one gets **Start the Game's Own Program**.
- Reports name the app's build, and a report sent after reopening Alloy carries the last run's saved log.
- A finding is no longer "Probably needs Steam running" when the run already says why it ended, and a GOG copy is never told to use Steam. Unreal's "SteamAPI failed to initialize" becomes "The game couldn't reach Steam".
- A crash an Unreal game handled is no longer shown as one. A crash written in a game's own log becomes a finding that names the file, and a crash reporter's long stack trace keeps only its first lines.
- "It ran DirectX 12" is said only when the game really drew with DirectX 12 (Unity games, games through Steam).
- New findings: a game that only runs with DirectX 12, videos with no decoder, a game that needs a newer OpenGL than a Mac has, an installer that can't make a folder at the top of the Mac's disk (Z:\Games), an installer step that fails without .NET, a picture upscaled beyond the display.
- Easy Anti-Cheat and BattlEye are named from their starter programs.
- "Turn on AVX" is no longer advised when AVX is already on.
- A game that stops for want of Microsoft's .NET Desktop Runtime is asked about it right away.
- A frozen game no longer gets a false "ran out of memory".
- A stuck game's report says what its thread capture holds, and a game that keeps failing is described as "closed with an error soon after starting, or didn't open".
- A report looks for a store game's own log beside the game's program, not the store's.
- Steam added from CrossOver's bottle left its web helper running after Steam quit. When Steam added as a game quits and only its helpers are left, Alloy now stops them in that environment, never in CrossOver. CrossOver's Steam on a game page says its games stay in CrossOver and points to **Find Steam Games in CrossOver**; Install from Steam goes to Alloy's own Steam when you have both.

## Sound and video

- **WebM** videos play (VP8, VP9, Vorbis, Opus). Dynasty Warriors: Origins stopped because of them.
- **Windows Media and MPEG-1 videos** play: ASF, WMV 7, 8 and 9, VC-1, WMA Pro, MPEG-1 and MPEG-2 video with MP2 sound.
- A game's movie never ended when the game asked for float sound, so a game waiting for its intro could wait forever.
- Sound stutter and looping in XAudio2 and XACT games: Wine mixed their sound at normal priority. LEGO Star Wars and the Need for Speed games are likely helped.
- A game's sound threads now get the priority they ask Windows for.
- When sound runs dry, the log says so, so a sound report finally has something to go by.

## Controllers

- PlayStation controllers now reach games as Xbox controllers. The 3.0.2 notes said they already did; that was wrong for DualShock 4 and DualSense. A DualShock 4 on USB was tested: every button, both sticks and both triggers. DualSense and Bluetooth are not tested. Persona 5 Royal, eFootball and Dark Souls III players reported this.
- A vibration a game holds stopped after one second. It now lasts until the game changes it. When macOS refuses a vibration, the log says why.
- The controller card says PlayStation pads reach games as Xbox controllers, and when a game needs Steam Input.

## Performance

- **Frame queue** is now a ceiling: a game that asks for 1 queued frame for less mouse delay gets 1, not 2.
- **Upscaling** at 3× no longer makes a picture larger than your display. A game left at the display's own size drew nine times its pixels. The Upscaling note says what 2× and 3× are for. Upscaling and its Sharp mode are no longer offered for games that draw with DirectX 12 alone, where they did nothing.
- Compiled shaders now stay in the game's own cache folder also when the game opens a window before DirectX. Before, about a quarter of reports showed "Failed to set Metal cache path", and those shaders could be deleted by macOS, which means more stutter later.
- The mouse in full-screen games running below the screen's resolution that read the pointer position (not raw input) got only about three quarters of its movement, unevenly. It now gets it all.

## Privacy and safety

- Reports remove sign-in tokens (Epic's, any web token), sign-in, machine and account IDs, computer and user names, email addresses (except support@flake.co.in), your Mac's name and the names of your drives.
- Reports hide the hardware IDs of sound devices and the Steam name a log shows.
- Alloy's server now removes the same personal details from every report it receives, including reports from older versions of Alloy, and the reports already stored were cleaned the same way.
- A report never carries another game's log.
- A report about Steam carries the end of Steam's updater log, and one where Steam couldn't sign in carries its connection log, both cleaned the same way. Steam's other logs, which show your account and pages visited, stay out.
- With advanced diagnostics on, a report also lists the controllers Wine finds.
- Answers and diagnostics now say whether you sent them or Alloy sent them by itself (after a failed start with automatic diagnostics on, or a check you agreed to). Nothing else about you is added.
- Answers to "Did the game work well?" carry Alloy's version and engine. The terms are version 7 and describe Messages, its boxes and what an answer carries.
- Games that use voice chat now get macOS's microphone question instead of freezing. Nothing is recorded until you allow it. While the question is open, a game is told recording isn't allowed after 5 seconds and carries on.
- Battle.net's certificate is trusted only after you agree, only for localbattle.net, and only after a check that it can't vouch for other sites.
- The anti-cheat list is inside Alloy, so nothing about your games is looked up online.
- Alloy never changes a CrossOver bottle.

## Tested

- On our Mac with the new engine: Cyberpunk 2077 (DirectX 12) to its title and through its benchmark with FSR 3 and DLSS Frame Generation; Hogwarts Legacy (DirectX 12) from the title into play in the castle; Hello Neighbor and Risk of Rain 2 (DirectX 11). All full screen and drawn correctly. Hello Neighbor, Risk of Rain 2 and Cyberpunk also ran under Metal's own checks with no errors from the new engine code.
- 52 engine test programs pass, one for most engine fixes, 64-bit and 32-bit where it applies, and 674 app tests pass.
- All seven stores installed from scratch and opened to their sign-in page. Signed in: Steam, EA app, Battle.net, GOG Galaxy and Amazon Games. Epic and Ubisoft Connect were opened to their sign-in windows, not signed in.
- Video: VP9 with Opus, VP8 with Vorbis, WMV 8 with WMA 2 and MPEG-1 with MP2 clips play to the end, and a real game video (Hello Neighbor's WMV) plays with sound. WMV 9 and VC-1 are not tested: we had no clip.
- Controllers: a DualShock 4 on USB. DualSense, Bluetooth and Xbox vibration are not tested.
- Clicked through in the app: Full resolution, Add to Applications (icon changes and opening a game with Alloy closed), Cover & background, the setup offer, the engine moved to another folder and back, the Epic new-launcher removal, the store sheet, Messages and the .NET install. Moving a real game to another drive and Steam using a library on another drive are not tested yet.
- Not tested, because we don't have them: the games named above that aren't listed here. Not tested on an M1 or M2 Mac, on macOS 14, or with a real external SSD.

## Get it

Alloy 3.0 and later install this update by themselves when you quit (or click **Restart Now**). Alloy 3.1 then offers its new engine (one click, 244 MB). Or download Alloy from [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-3.1.zip` · 7.3 MB · Apple silicon and Intel, macOS 14+ · notarized by Apple\
SHA-256 `df212ecd183fe852614f7cf4d0047130394c277eef1a4679c7861e65c1bc0493`

Engine `alloy-dxmt-dx12-3.1-cx26.3-1.tar.xz` · 244 MB\
SHA-256 `ce840b51167f8eab7fa0da3b337147e5dc84370edb900fe0db8585875ebee41a`

Alloy is free and open source under GPL-3.0, made by a Computer Science student. Thank you for playing.
