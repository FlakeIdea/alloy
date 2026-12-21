/* Measures how smoothly and how late mouse motion reaches a Windows program, the two ways games read it:
 *   raw     raw input (WM_INPUT), as Unreal Engine, Unity's input system and Source with m_rawinput do
 *   center  the cursor put back in the middle every frame and the motion read from where it went
 *           (GetCursorPos / SetCursorPos), as many older games and some menus do
 * The window covers the screen, the cursor is hidden and confined, and messages are read once per "frame".
 *
 *   mouselag.exe <raw|center> <frame-ms> <seconds> [width height]
 * With a width and height it first sets that display mode, as a fullscreen game at its own resolution does.
 *
 * Prints, for the frames that had motion coming in: how much arrived per frame (mean, spread as a percentage of the
 * mean: lower is smoother), frames in the middle of steady motion that got none (stalls), and for raw input how old
 * each move was when the program read it (GetMessageTime, which Wine sets from the macOS event's own time).
 * Drive it from the Mac with mousemoves (same folder) at a steady rate.
 *
 * x86_64-w64-mingw32-gcc -O2 -o mouselag.exe mouselag.c -luser32 -lgdi32
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define MAX_FRAMES 20000
#define MAX_MOVES 200000
static long frame_abs[MAX_FRAMES];
static int frames;
static long cur_abs, total_abs, raw_moves;
static int lat[MAX_MOVES];
static int lats;
static int use_raw;

static LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l)
{
    if (m == WM_INPUT && use_raw)
    {
        RAWINPUT in; UINT size = sizeof in;
        if (GetRawInputData((HRAWINPUT)l, RID_INPUT, &in, &size, sizeof(RAWINPUTHEADER)) != (UINT)-1 &&
            in.header.dwType == RIM_TYPEMOUSE && !(in.data.mouse.usFlags & MOUSE_MOVE_ABSOLUTE))
        {
            long d = labs(in.data.mouse.lLastX) + labs(in.data.mouse.lLastY);
            if (d)
            {
                cur_abs += d; raw_moves++;
                if (lats < MAX_MOVES) lat[lats++] = (int)(GetTickCount() - (DWORD)GetMessageTime());
            }
        }
    }
    else if (m == WM_SETCURSOR) { SetCursor(NULL); return TRUE; }
    return DefWindowProcA(h, m, w, l);
}

static int cmp_int(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }

int main(int argc, char **argv)
{
    use_raw = argc > 1 ? strcmp(argv[1], "center") != 0 : 1;
    int frame_ms = argc > 2 ? atoi(argv[2]) : 16, seconds = argc > 3 ? atoi(argv[3]) : 10;
    /* Optional: a game's own resolution, set as a fullscreen game sets it (ChangeDisplaySettings). */
    if (argc > 5)
    {
        DEVMODEA dm = {0};
        dm.dmSize = sizeof dm; dm.dmPelsWidth = atoi(argv[4]); dm.dmPelsHeight = atoi(argv[5]);
        dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
        LONG res = ChangeDisplaySettingsA(&dm, CDS_FULLSCREEN);
        fprintf(stderr, "mouselag: display mode %sx%s: %s\n", argv[4], argv[5], res == DISP_CHANGE_SUCCESSFUL ? "set" : "failed");
    }
    WNDCLASSA wc = {0};
    wc.lpfnWndProc = proc; wc.hInstance = GetModuleHandleA(NULL); wc.lpszClassName = "mouselag";
    wc.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH);
    RegisterClassA(&wc);
    int w = GetSystemMetrics(SM_CXSCREEN), hgt = GetSystemMetrics(SM_CYSCREEN);
    HWND win = CreateWindowExA(WS_EX_TOPMOST, "mouselag", "mouselag", WS_POPUP | WS_VISIBLE, 0, 0, w, hgt,
                               NULL, NULL, wc.hInstance, NULL);
    SetForegroundWindow(win); SetFocus(win); SetCapture(win);
    if (use_raw) { RAWINPUTDEVICE dev = {1, 2, 0, win}; RegisterRawInputDevices(&dev, 1, sizeof dev); }
    RECT r = {0, 0, w, hgt}; ClipCursor(&r); ShowCursor(FALSE);
    POINT center = {w / 2, hgt / 2};
    SetCursorPos(center.x, center.y);
    fprintf(stderr, "mouselag: ready, %s, screen %dx%d, frame %d ms, foreground %s\n", use_raw ? "raw" : "center",
            w, hgt, frame_ms, GetForegroundWindow() == win ? "yes" : "no");
    fflush(stderr);

    DWORD end = GetTickCount() + seconds * 1000;
    while (GetTickCount() < end && frames < MAX_FRAMES)
    {
        MSG msg;
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        if (!use_raw)
        {
            POINT p; GetCursorPos(&p);
            cur_abs = labs(p.x - center.x) + labs(p.y - center.y);
            if (p.x != center.x || p.y != center.y) SetCursorPos(center.x, center.y);
        }
        frame_abs[frames++] = cur_abs;
        total_abs += cur_abs;
        cur_abs = 0;
        Sleep(frame_ms);
    }

    /* Only the frames between the first and the last that had motion: the steady part of the stream. */
    int first = 0, last = frames - 1;
    while (first < frames && !frame_abs[first]) first++;
    while (last > first && !frame_abs[last]) last--;
    int n = last - first + 1, stalls = 0;
    double sum = 0, sq = 0;
    long maxf = 0;
    for (int i = first; i <= last; i++)
    {
        sum += frame_abs[i];
        if (!frame_abs[i]) stalls++;
        if (frame_abs[i] > maxf) maxf = frame_abs[i];
    }
    double mean = n > 0 ? sum / n : 0;
    for (int i = first; i <= last; i++) sq += (frame_abs[i] - mean) * (frame_abs[i] - mean);
    double sd = n > 1 ? sqrt(sq / (n - 1)) : 0;
    fprintf(stderr, "mouselag: %s total %ld in %d frames with motion; per frame mean %.2f, spread %.1f%%, max %ld, "
            "stalls %d (%.1f%%)", use_raw ? "raw" : "center", total_abs, n, mean, mean > 0 ? 100 * sd / mean : 0,
            maxf, stalls, n > 0 ? 100.0 * stalls / n : 0);
    if (lats)
    {
        qsort(lat, lats, sizeof lat[0], cmp_int);
        fprintf(stderr, "; %ld moves, age when read: median %d ms, 95%% %d ms, max %d ms", raw_moves,
                lat[lats / 2], lat[lats * 95 / 100], lat[lats - 1]);
    }
    fprintf(stderr, "\n");
    fflush(stderr);
    if (argc > 5) ChangeDisplaySettingsA(NULL, 0);
    return 0;
}
