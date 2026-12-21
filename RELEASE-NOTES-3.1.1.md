# Alloy 3.1.1

A small update with one fix, for anyone who plays with a wired Xbox controller.

## Controllers

- **Likely fixed: wired Xbox controllers weren't seen by games or Steam on Alloy 3.1.** macOS still recognised the
  controller, but games, Steam and Wine's controller panel (joy.cpl) didn't. A change in 3.1 that made PlayStation
  controllers work fully turned off the way macOS hands Xbox controllers to programs. Alloy's engine now reads
  PlayStation and Nintendo controllers with SDL's own drivers, as in 3.1, and every other controller, wired Xbox
  controllers included, through macOS's Game Controller framework, as in 3.0.2. Thank you to the player who found this
  and tested both engines side by side.

## Alloy Game Engine DirectX 1–12 3.1.1

- Alloy offers the new engine with one click and moves your games to it. Only the controller files changed
  (`winebus.so` and SDL2); everything else is the same as engine 3.1.
- If you need the 3.1 behaviour back for a controller, add the environment variable `SDL_JOYSTICK_MFI` to the game
  (Game › Environment variables): `0` reads every controller with SDL's own drivers, `1` every controller through
  macOS's framework.

## Tested

- The engine starts its controller service exactly as engine 3.1 does, in a fresh environment.
- Not yet tested with a wired Xbox controller connected: if yours still isn't seen, please send a report from Alloy.
