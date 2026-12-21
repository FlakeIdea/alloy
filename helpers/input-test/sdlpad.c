/* Native check of a controller through the engine's own SDL (the library winebus reads controllers with), so a
 * Wine-side problem can be told apart from an SDL-side one.
 *   clang -arch x86_64 -O2 -I/opt/homebrew/include -o sdlpad sdlpad.c <engine>/wine/lib/libSDL2-2.0.0.dylib -Wl,-rpath,<engine>/wine/lib
 *   ./sdlpad [seconds]
 * Prints the controller SDL finds and every button and axis change, the way winebus's SDL bus gets them. */
#include <SDL2/SDL.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 25;
    SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
    if (SDL_Init(SDL_INIT_GAMECONTROLLER | SDL_INIT_JOYSTICK | SDL_INIT_HAPTIC) < 0) { printf("SDL_Init: %s\n", SDL_GetError()); return 1; }
    SDL_version v; SDL_GetVersion(&v); printf("SDL %d.%d.%d\n", v.major, v.minor, v.patch);
    Uint32 end = SDL_GetTicks() + seconds * 1000, last_axis[SDL_CONTROLLER_AXIS_MAX] = {0};
    SDL_GameController *pad = NULL;
    while (SDL_GetTicks() < end)
    {
        SDL_Event e;
        while (SDL_PollEvent(&e))
        {
            if (e.type == SDL_CONTROLLERDEVICEADDED && !pad)
            {
                pad = SDL_GameControllerOpen(e.cdevice.which);
                SDL_Joystick *j = SDL_GameControllerGetJoystick(pad);
                printf("added: %s | type %d | vendor %04x product %04x | axes %d buttons %d | rumble %s\n",
                       SDL_GameControllerName(pad), SDL_GameControllerGetType(pad), SDL_JoystickGetVendor(j),
                       SDL_JoystickGetProduct(j), SDL_JoystickNumAxes(j), SDL_JoystickNumButtons(j),
                       SDL_GameControllerHasRumble(pad) ? "yes" : "no");
                printf("rumble -> %d\n", SDL_GameControllerRumble(pad, 0xffff, 0xffff, 800));
            }
            else if (e.type == SDL_CONTROLLERDEVICEREMOVED) printf("removed\n");
            else if (e.type == SDL_JOYBUTTONDOWN) printf("%5.1fs raw button %d\n", SDL_GetTicks() / 1000.0, e.jbutton.button);
            else if (e.type == SDL_JOYHATMOTION) printf("%5.1fs raw hat %d\n", SDL_GetTicks() / 1000.0, e.jhat.value);
            else if (e.type == SDL_JOYAXISMOTION && abs(e.jaxis.value) > 20000) printf("%5.1fs raw axis %d %d\n", SDL_GetTicks() / 1000.0, e.jaxis.axis, e.jaxis.value);
            else if (e.type == SDL_CONTROLLERBUTTONDOWN)
                printf("%5.1fs button %s\n", SDL_GetTicks() / 1000.0, SDL_GameControllerGetStringForButton(e.cbutton.button));
            else if (e.type == SDL_CONTROLLERAXISMOTION && abs(e.caxis.value - (int)(Sint16)last_axis[e.caxis.axis]) > 8000)
            {
                last_axis[e.caxis.axis] = (Uint16)e.caxis.value;
                printf("%5.1fs axis %s %d\n", SDL_GetTicks() / 1000.0, SDL_GameControllerGetStringForAxis(e.caxis.axis), e.caxis.value);
            }
            fflush(stdout);
        }
        SDL_Delay(5);
    }
    if (!pad) printf("RESULT: SDL found no controller\n");
    SDL_Quit();
    return 0;
}
