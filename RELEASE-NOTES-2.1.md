# Alloy 2.1

Replies to your reports, right in Alloy, and reports that show what went wrong.

## Replies from Flake
- When you send a diagnostics report, Flake can now reply to it. The reply shows up under Messages in Alloy, and you can answer back from there.
- Only the Mac that sent the report can read or add to the conversation. Alloy makes a random key when it sends the report and keeps it on your Mac. Our server keeps only a one-way hash of it, and nothing that says who you are.
- Alloy only checks for replies while a conversation is open: when it opens, every 3 hours while it runs, and when you open Messages. It stops 60 days after the last message.
- Reports sent from Alloy 2.0 or earlier can't be answered in Alloy. If you need help with one, send it again from 2.1.

## Clearer reports
- Reports include the end of the game's own log, for Unity and Unreal Engine games. Most in-game errors end up there, not in Wine's output.
- They say how long the game ran, which DirectX versions it uses in words, and whether the Mac was hot enough for macOS to slow it down.
- The Mac details are no longer listed twice.
- Reports hide the Windows user folder named after your Mac account, as well as your Mac's own user folder.

## Privacy
- The Terms & Privacy describe replies. It's still version 5, so you won't be asked to accept them again.

## Get it
Check for Updates in Alloy, or [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-2.1.zip` · 4.5 MB · Apple silicon and Intel, macOS 14+
SHA-256 `fea0673301c2f10f2c6479030ff2853604a6b3ce75629bedc2472b244af7e341`

282 tests pass. Free and open source under GPL-3.0.
