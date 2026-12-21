/* Controller test for Alloy: what a Windows game sees through XInput, and whether vibration reaches the pad.
 *
 *   x86_64-w64-mingw32-gcc -O2 -o padtest.exe padtest.c -lxinput
 *   wine padtest.exe [seconds]
 *
 * Prints every connected XInput slot, then each change of buttons, triggers and sticks for the given time
 * (default 40 s), after waiting up to 3 minutes for one to connect. It vibrates the pad for a second at the start (strong motor, then weak), and again while A
 * (Cross on a PlayStation pad) is held. Prints nothing personal. */
#include <windows.h>
#include <xinput.h>
#include <stdio.h>
#include <stdlib.h>

static const char *names[] = { "Up", "Down", "Left", "Right", "Start/Options", "Back/Share", "L3", "R3",
                               "LB/L1", "RB/R1", "?", "?", "A/Cross", "B/Circle", "X/Square", "Y/Triangle" };

static void buttons(WORD b, char *out, size_t size)
{
    out[0] = 0;
    for (int i = 0; i < 16; i++)
        if (b & (1 << i)) { strncat(out, names[i], size - strlen(out) - 2); strncat(out, " ", size - strlen(out) - 1); }
}

static void rumble(DWORD pad, WORD strong, WORD weak)
{
    XINPUT_VIBRATION v = { strong, weak };
    DWORD r = XInputSetState(pad, &v);
    printf("vibration strong=%u weak=%u -> %s\n", strong, weak, r == ERROR_SUCCESS ? "accepted" : "refused");
    fflush(stdout);
}

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 40;
    DWORD pad = (DWORD)-1;
    /* Wait up to 3 minutes for a controller to turn up (it may be asleep: press PS). */
    printf("Waiting for a controller (press PS)...\n"); fflush(stdout);
    for (int t = 0; t < 1800 && pad == (DWORD)-1; t++)
    {
        XINPUT_STATE s;
        for (DWORD i = 0; i < XUSER_MAX_COUNT && pad == (DWORD)-1; i++) if (XInputGetState(i, &s) == ERROR_SUCCESS) pad = i;
        if (pad == (DWORD)-1) Sleep(100);
    }
    pad = (DWORD)-1;
    for (DWORD i = 0; i < XUSER_MAX_COUNT; i++)
    {
        XINPUT_CAPABILITIES caps;
        if (XInputGetCapabilities(i, 0, &caps) == ERROR_SUCCESS)
        {
            printf("slot %lu: connected, type %u subtype %u, motors %u/%u\n", i, caps.Type, caps.SubType,
                   caps.Vibration.wLeftMotorSpeed, caps.Vibration.wRightMotorSpeed);
            if (pad == (DWORD)-1) pad = i;
        }
        else printf("slot %lu: empty\n", i);
    }
    fflush(stdout);
    if (pad == (DWORD)-1) { printf("RESULT: no controller reaches Windows programs\n"); return 1; }

    rumble(pad, 65535, 0); Sleep(700);
    rumble(pad, 0, 65535); Sleep(700);
    rumble(pad, 0, 0);

    XINPUT_STATE last = {0};
    int vibrating = 0, changes = 0;
    DWORD end = GetTickCount() + seconds * 1000;
    printf("Press buttons and move the sticks; hold Cross to vibrate (%d s)\n", seconds); fflush(stdout);
    while (GetTickCount() < end)
    {
        XINPUT_STATE s;
        if (XInputGetState(pad, &s) != ERROR_SUCCESS) { printf("controller disconnected\n"); break; }
        XINPUT_GAMEPAD *g = &s.Gamepad, *o = &last.Gamepad;
        int moved = abs(g->sThumbLX - o->sThumbLX) > 6000 || abs(g->sThumbLY - o->sThumbLY) > 6000
                 || abs(g->sThumbRX - o->sThumbRX) > 6000 || abs(g->sThumbRY - o->sThumbRY) > 6000
                 || abs(g->bLeftTrigger - o->bLeftTrigger) > 40 || abs(g->bRightTrigger - o->bRightTrigger) > 40;
        if (g->wButtons != o->wButtons || moved)
        {
            char b[256]; buttons(g->wButtons, b, sizeof b);
            printf("buttons [%s] L2 %3u R2 %3u  left %6d %6d  right %6d %6d\n", b, g->bLeftTrigger, g->bRightTrigger,
                   g->sThumbLX, g->sThumbLY, g->sThumbRX, g->sThumbRY);
            fflush(stdout);
            last = s; changes++;
        }
        int want = (g->wButtons & XINPUT_GAMEPAD_A) != 0;
        if (want != vibrating) { rumble(pad, want ? 40000 : 0, want ? 40000 : 0); vibrating = want; }
        Sleep(8);
    }
    rumble(pad, 0, 0);
    printf("RESULT: controller in slot %lu, %d changes seen\n", pad, changes);
    return 0;
}
