# Alloy 1.1

A new look, and far fewer trips to the Advanced page.

## New look
- Rebuilt around your games: their banner art fills the window and fades into the page, with Liquid Glass controls on top (macOS 26 and later; earlier macOS uses the system's translucent material).
- Pages use frosted glass cards that take on the colour of the game's art, and one font throughout.
- Every page shows the blurred art of the game on the Games page's banner, and changes as the banner moves on to your other games. Graphite when there's no game yet. Reduce Transparency and Increase Contrast make them solid.
- If a game has no artwork on your Mac, Alloy looks up its banner, logo and box art on Steam's store once. Only the game's name is sent, and you can turn this off in Settings.
- Pages are centred and scale with the window. Every setting now says what it does.

## Stores
- Every store shows on the Games page with its logo: in colour once installed, greyed out until then. Click a greyed-out store to install it.
- Store pages are redesigned: the store's own colours and logo across the top, your games from that store as covers, and three steps from signing in to playing. Graphics and controller settings stay on each game's own page.
- Download progress for Steam and Epic games now moves as the game downloads, with how many GB are done. Before, Steam's bar sat at 0% until the end. Other stores show their progress in their own window.
- Cyberpunk 2077 from Steam starts straight into the game, skipping CD Projekt's REDlauncher, which crashed under Wine before the game could open.
- Games from a store stay in that store's environment when you change their graphics path. Before, switching graphics could move a Steam game out, so it failed to start and showed up twice in the library. Alloy repairs games this already happened to when it opens.
- If you pick D3DMetal for a store game and the store's engine doesn't include it, Alloy says so plainly and explains how to add D3DMetal, instead of moving the game to an engine too old to run the store.
- New: Add Another Store. Install any game store or launcher from its installer file or download link, into its own environment. Alloy warns you to install only from sources you trust.
- New: install Windows apps and games that developers hand out as .msix or .appx packages (including bundles), from Add Game > Install from Setup File or Package, or by dropping the file on the library. Alloy unpacks the program into its own environment and adds it; nothing runs until you start it. Microsoft Store and Xbox / Game Pass downloads are encrypted and tied to a Microsoft licence, so Alloy can't install those, and Universal Windows (UWP) apps can't run under Wine.

## Messages from Alloy
- A new Messages button next to Ready. Anything you put off with Not Now waits there until you deal with it, including "Did the game work well?" questions you didn't answer.
- Only one question shows at the bottom of the window at a time, and they no longer cover the page.

## Less setup
- An environment is set up automatically the first time a game starts in it.
- You can change a game's graphics path right on its page. If the path needs a different engine, or D3DMetal from Apple's Game Porting Toolkit, Alloy moves the game or adds it for you.
- The Environments page now just lists your environments and game engines.
- When a newer game engine is installed, Alloy offers to delete the older builds and moves their environments onto the new one.
- When you remove a game, Alloy asks right away whether to delete its environment too, shows how much space it takes, and lists what you'd lose (saves inside it, sign-ins, set-up, and the game itself when it was installed there). It's kept unless you tick the box, and a deleted one goes to the Trash. If a game's folder disappears, Alloy offers to remove it and its environment. Saves are backed up first when save backups are on.

## Smoother play
- Steam's overlay is now off in games by default, because under Wine it caused lag spikes in the first few minutes of play. You can turn it back on in Settings.
- If Steam is already open, Alloy finds it reliably, so games start directly instead of going through Steam.
- Graphics logging is quieter while you play.
- The library banner stops cycling while a game is running.
- Switching between Games, Setup and Advanced is much faster.
- Scrolling the Games page is smoother: cards no longer light up one after another as they pass under the pointer. Hover effects come back as soon as you move the mouse.
- Alloy's window no longer goes into full-screen mode, where scrolling lagged. The green button now makes it fill the screen as a normal window. Games still play full screen.
- Scrolling with a mouse wheel is now smooth: each notch glides the page instead of jumping it. Trackpads work as before.
- Scrolling stays smooth while Steam or a game is running and Alloy is in front. Before, the game's output redrew every page several times a second.
- Includes the frame generation and RTX 4090 / DLSS fixes, and the Metal guard that stops Cyberpunk 2077 crashing with ray tracing on D3DMetal.

## Getting help
- After Diagnostics runs, you can send the report to Alloy with one click. Usually issues are fixed within a week by the developers. Nothing is sent unless you click Send, and you can choose Email Instead.
- If a game fails to open three times in a row, Alloy suggests sending its diagnostics report.

## Privacy
- Alloy now sends an anonymous daily "opened" count, with no ID, name or hardware details, so we know roughly how many people use it. You can turn it off in Settings.
- The Terms & Privacy have been updated (version 5), so you'll be asked to accept them again.
