# Alloy 2.0

A new look, every store on the Games page, and a lot less to set up by hand.

## Look
- The window is built around your games. Their banner art fills the top and fades into the page, and the other pages pick up the colours of whichever game is on the banner.
- Buttons and drop-down menus are solid glass with full-strength text, so you can read them over any picture. On macOS 26 the controls use Liquid Glass.
- No artwork for a game on your Mac? Alloy looks up its banner, logo and box art on Steam's store once. Only the game's name is sent, and Settings › Artwork turns it off.
- The game engine list on the Environments page reads evenly: the engine's name on one line, its details underneath, and the graphics it supports as short tags.

## Stores
- Every store shows on the Games page with its logo. Installed stores are in colour; click a greyed-out one to install it.
- Store pages are new: the store's own colours across the top, and your games from that store as covers.
- Steam and Epic downloads show real progress, in GB. Steam's bar used to sit at 0% until the end.
- Add Another Store installs any launcher from its installer file or download link.
- Install from Setup File or Package also takes .msix and .appx packages. Microsoft Store and Game Pass downloads still can't be installed: they're encrypted and tied to a Microsoft licence.
- Cyberpunk 2077 from Steam starts straight into the game instead of REDlauncher, which crashed under Wine.
- Changing a store game's graphics no longer moves it out of its store's environment. Games this happened to are repaired when Alloy opens.

## DirectX 12
- Alloy now reads each store game's own program to tell which DirectX it uses. It used to read the store app instead, so every Steam and Epic game looked like DirectX 11 and DirectX 12-only games such as Cyberpunk 2077 were left on DXMT, where they can't start.
- Steam and Epic games can use D3DMetal without leaving their store, so they keep their sign-in and saves. D3DMetal still isn't included: it comes from Apple's Game Porting Toolkit, which you download yourself.
- A DirectX 12-only game says so on its page, with an Add D3DMetal button that adds it and switches the game over.
- Games with NVIDIA DLSS Frame Generation offer to switch to D3DMetal. Frame generation needs D3DMetal 4. We haven't tested it in a game yet.

## Less setup
- An environment sets itself up the first time a game starts in it.
- Change a game's graphics right on its page. If that needs another engine or D3DMetal, Alloy moves the game or adds it.
- When a newer game engine is installed, Alloy offers to remove the older ones and moves their environments over.
- Removing a game asks whether to delete its environment too, shows how much space that frees and what's inside it, and keeps it unless you tick the box. Deleted environments go to the Trash.

## Smoother
- Steam's overlay is off in games by default. Under Wine it caused lag spikes in the first minutes of play. Settings turns it back on.
- Alloy finds Steam reliably when it's already open, so games start directly.
- Mouse-wheel scrolling glides instead of jumping, and stays smooth while a game runs.
- Alloy's own window no longer goes into macOS full screen, where scrolling lagged. Games still play full screen.

## If something goes wrong
- Alloy stops an environment that runs away, for example one that keeps starting copies of Wine's desktop until the Mac slows to a crawl. It tells you what happened and deletes nothing.
- Wine won't start from a folder path over 200 characters, which is what caused that, and Alloy says how to fix it.
- After Diagnostics runs you can send us the report in one click, or by email. Nothing is sent until you click Send.
- Things you put off with Not Now wait under Messages, next to Ready. Only one question shows at a time.

## Removed
- The CrossOver bottle list. Alloy no longer reads CrossOver's bottles; it only shows its own environments.
- Advanced › Performance, the page for comparing imported frame-time recordings. The performance overlay (⌥⌘M) is still there.

## Privacy
- Alloy counts how many Macs open it each day. It sends its version and whether this is its first time today, this week, this month or ever, with no ID, name or hardware details. Settings › Usage count turns it off.
- The Terms & Privacy are updated (version 5), so you'll be asked to accept them again.
