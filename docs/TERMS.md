<!-- Generated from Sources/AlloyCore/Guides/Guides.swift by `alloyctl write-docs docs`. Edit that file instead. -->

# Alloy Terms of Use

_Version 7, last updated 18 December 2026_

Alloy is free, open-source software made by Flake. These terms explain what it does, what it doesn't, and what you agree to by using it. They are written to be read.

## 1. What Alloy is

Alloy lets Windows games and programs run on Macs using Wine, DXMT and other open-source components. It does not contain, sell or provide any games.

Alloy is an independent project. It is not made by, endorsed by or affiliated with CodeWeavers, Apple, Microsoft, Valve, Epic Games, Electronic Arts, Ubisoft, GOG, Blizzard, NVIDIA or any game publisher. Their names and trademarks belong to them and are used only to describe compatibility.

## 2. Licences

Alloy's source code is published at github.com/FlakeIdea/alloy under the GNU General Public License, version 3 (GPL-3.0). The game engine and the components Alloy downloads come under their own open-source licences, which are included with them and listed under Open-Source Licences in the Help menu. The game engine's complete source code is published with each engine release at github.com/FlakeIdea/alloy-engine.

Nothing in these terms limits the rights those open-source licences give you.

## 3. Your games

Use Alloy only with games and software you have the right to use. Alloy does not remove copy protection or DRM and must not be used to run pirated software.

Each game's own licence and terms still apply when it runs in Alloy.

## 4. Game stores and accounts

Store apps such as Steam and the Epic Games Launcher run in Alloy like any Windows program. You sign in inside the store's own window: Alloy never sees, stores or sends your store password.

Each store's own terms apply to your account and the games you get there.

## 5. Acceptable use

Don't use Alloy to infringe copyright, get around copy protection, cheat in online games, or get around a network's rules or filters.

## 6. Online games and anti-cheat

Some online games use anti-cheat software that does not work in Wine or may react to it. Playing online games through Alloy is at your own risk. The Alloy authors are not responsible for account suspensions or bans.

Networks at schools and workplaces often block game stores and online games. Alloy tells you when it finds this and never tries to get around a network's filter.

## 7. Downloads from other publishers

With your permission, Alloy downloads software from its publishers: the game engine from the Alloy release site, the Visual C++ runtime from Microsoft, Wine Mono from WineHQ, Rosetta 2 from Apple, and game store apps from their publishers (Steam from Valve, the Epic Games Launcher from Epic Games, the EA app from EA, Ubisoft Connect from Ubisoft, GOG Galaxy from GOG and Battle.net from Blizzard). Each comes under its publisher's own terms, which you accept when you install it.

The game engine, the Visual C++ runtime and Wine Mono are checked against a published checksum before they are installed. Store apps change too often for that, so they are downloaded over HTTPS straight from their publishers' own servers, and a download that ends up anywhere else is refused. Each publisher is responsible for its own software.

## 8. Privacy

Alloy has no account and collects no personal information. It doesn't track what you do in it or which games you play.

Once a day, Alloy tells flake.co.in that it was opened, so Flake knows how many people use it. It sends its version number and four yes or no answers: whether this is the first time it was counted today, this week, this month and ever. There is no ID, name or detail about your Mac, so Flake only ever sees totals. You can turn this off in Settings.

After you play a game, Alloy asks whether it worked well. Only if you answer does it send anything: the game's name, your Yes or No, Alloy's version, the name of the engine the game ran on, and, if it didn't work well, anything you write. Flake stores that with the time it arrived, not your IP address or anything else about you or your Mac, and uses it to find which games need fixing. A No also carries a random key that only your Mac keeps, so Flake can answer it under Messages (unless a diagnostic report goes with the answer: then the report's conversation is the one). Not Now sends nothing, and you can turn the question off in Settings.

Logs and diagnostic reports stay on your Mac unless you send one. Diagnostics offers to send a report to Flake after it checks a game, and Alloy suggests it when a game keeps crashing. A report goes to support@flake.co.in only when you click Send, or when you answer that a game didn't run well while “Send diagnostics when a game doesn't run well” is on (you choose during setup, and can turn it off in Settings at any time), or when you then switch the game to D3DMetal from Alloy's suggestion, which says first that the report, with a note that you changed the game to D3DMetal, goes with the switch (only the note, when the report already went with your answer). A report holds your Mac's model, chip and macOS version, Alloy's version, the game's name, settings and files Alloy found, the engine, the findings, how the game ran (frame rate while metrics showed, CPU and memory use, and whether the Mac was hot or in Low Power Mode) and the end of the game's log, plus anything you write. Reports remove your home folder path and anything that looks like a password or token, and Preview shows all of it first. Flake uses reports only to fix the problem and deletes them once it is fixed.

Settings has a switch, “Send advanced diagnostics”, that is off unless you turn it on; Settings lists what it adds before you do. While it is on, a report you send also holds the complete logs of the game's recent runs, the names and sizes of the files in the game's folder (never what is in them) and the end of any log or crash file the game wrote there, every Alloy setting for the game and for Alloy, the Windows settings of the game's environment, and your Mac's memory and display. Diagnostics can then also run a game once, when you ask it to, with Apple's graphics checks and extra error logging, and sends what they report when you quit the game. The same things are removed first as from every report, and nothing outside the game's folder, its environment and Alloy's Logs folder is read.

Under Messages you can write to Flake. A message you start is sent with Alloy's version and, if you pick one, a game's name; nothing else about you or your Mac goes with it. A report, a No and a message you start each carry a random key that only your Mac keeps, so Flake can reply to you under Messages and you can answer. While you have a conversation, Alloy asks flake.co.in for replies when it opens and every few minutes, never while a game is running, sending only the conversation's number and that key. The server keeps a scrambled copy of the key, never anything that says who you are. A conversation stops when you remove it, when Flake deletes it, or 60 days after its last message.

Flake's messages can carry a box that offers something: showing where a switch is, switching a game to another engine, recommended settings for a game, sending a game's diagnostic report, or updating Alloy. A box can only offer what Alloy's own pages offer. Nothing changes and nothing is sent unless you click it; it shows what would change first, and the same box puts things back. When you use or undo a box, Alloy says so to Flake in that conversation, with the game's name. A box that says it then sends diagnostics sends the report of that game's next run into the conversation; you can stop that in the conversation before you play. A report sent from an older Alloy may be answered automatically with a note that a newer Alloy is out.

For games without artwork on your Mac, Alloy looks the game's name up in Steam's store once and downloads its banner and box art. Only the name is sent. You can turn this off in Settings.

Apart from these, Alloy connects to the internet only for the downloads above, to check the list of available game engines, to check whether game stores can be reached (it asks each store's sign-in server and Apple's connectivity page for an answer), and once a day, unless you turn it off in Settings, to check flake.co.in for a newer Alloy. When there is one, Alloy downloads it from flake.co.in, checks it against its published checksum and installs it when you quit Alloy, unless you turn off “Install updates automatically” in Settings; then it waits for you to click Install. These requests send nothing about you. Those servers see your IP address, as any website does.

Games you run may connect to the internet and your local network themselves, as they do on Windows. macOS asks you before a game first looks for devices on your local network.

## 9. Running Windows programs

Windows programs run with your normal user permissions inside their own environment. Alloy asks before running a program for the first time and never runs one with administrator rights. Only run software you trust.

## 10. No warranty

Alloy is provided “as is”, without warranty of any kind. Not every game works, performance varies between games and Macs, and games can crash or lose unsaved progress. Keep backups of save games you care about.

## 11. Limitation of liability

To the extent the law allows, the authors and contributors of Alloy are not liable for any damage or loss from using it, including lost data, lost game progress or actions taken against game accounts.

Nothing in these terms removes rights you have under consumer protection law where you live.

## 12. Contact

Questions about these terms, licences, the source code or a trademark concern: email support@flake.co.in, or open an issue at github.com/FlakeIdea/alloy.

## 13. Changes

These terms may change in a later version of Alloy. If they change in a way that matters, Alloy shows them again and asks you to accept them before you continue.
