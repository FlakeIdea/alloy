# Alloy 2.1.1

A fix for DirectX 11 games that slow down after a while on 60 Hz displays.

## Fixed
- Some DirectX 11 games ran smoothly at first, then got slower after about 30 seconds on Macs with a 60 Hz display. Switching to fullscreen and back fixed it for a while. With the frame rate limit set to the display's maximum, Alloy no longer adds its own limiter on top of the display's refresh, so frames don't pile up.
- Lower limits you choose, such as 30 or 45 FPS, work as before.

## Get it
Check for Updates in Alloy, or [flake.co.in/alloy](https://flake.co.in/alloy).

`Alloy-2.1.1.zip` · 4.5 MB · Apple silicon and Intel, macOS 14+
SHA-256 `b48504e9dda43233d3096e1054e679c350c7655f0ff18e66819afdf0f8ef0e7c`

282 tests pass. Free and open source under GPL-3.0.
