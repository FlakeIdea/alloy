# Mouse-look test

Measures how much mouse motion reaches a Windows program that reads the mouse as an Unreal Engine 4 game does
(raw input, hidden cursor, messages read once per frame).

- `rawmouse.c`: the Windows side. `x86_64-w64-mingw32-gcc -O2 -o rawmouse.exe rawmouse.c -luser32 -lgdi32`,
  then run `rawmouse.exe <frame-ms> <seconds>` in an environment; it prints the total motion it received.
- `mousemoves.swift`: the Mac side. `swiftc -O mousemoves.swift -o mousemoves`, then
  `mousemoves "50,0" 60 125` (to the screen's right edge) and `mousemoves "12,0;12,0;-1,0" 100 125` (pushing at the
  edge with a little jitter). It needs permission to post events, and the test window must be in front.

Sent: about 6090 (787 from a click at x 787, 3000, 2300). Received with messages read every 40 ms: 4453 before
`patches/wine/0018`, 6158 with it (2026-12-12, M4, macOS 27.3, 1800x1169 display).
