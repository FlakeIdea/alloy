/* Reads the mouse as an Unreal Engine 4 game does (raw input, cursor hidden and confined to the screen, messages read
   once per "frame") and adds up the motion that arrives.  rawmouse.exe <frame-ms> <seconds>  → prints the totals. */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
static long sum_x, sum_y, raw_events, abs_events, move_msgs;
static LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_INPUT) {
        RAWINPUT in; UINT size = sizeof in;
        if (GetRawInputData((HRAWINPUT)l, RID_INPUT, &in, &size, sizeof(RAWINPUTHEADER)) != (UINT)-1 && in.header.dwType == RIM_TYPEMOUSE) {
            raw_events++;
            if (in.data.mouse.usFlags & MOUSE_MOVE_ABSOLUTE) abs_events++;
            else { sum_x += in.data.mouse.lLastX; sum_y += in.data.mouse.lLastY; }
        }
    } else if (m == WM_MOUSEMOVE) move_msgs++;
    else if (m == WM_SETCURSOR) { SetCursor(NULL); return TRUE; }
    return DefWindowProcA(h, m, w, l);
}
int main(int argc, char **argv) {
    int frame_ms = argc > 1 ? atoi(argv[1]) : 40, seconds = argc > 2 ? atoi(argv[2]) : 10;
    WNDCLASSA wc = {0}; wc.lpfnWndProc = proc; wc.hInstance = GetModuleHandleA(NULL); wc.lpszClassName = "rawmouse";
    wc.hbrBackground = (HBRUSH)GetStockObject(DKGRAY_BRUSH);
    RegisterClassA(&wc);
    int w = GetSystemMetrics(SM_CXSCREEN), h = GetSystemMetrics(SM_CYSCREEN);
    HWND win = CreateWindowExA(WS_EX_TOPMOST, "rawmouse", "rawmouse", WS_POPUP | WS_VISIBLE, 0, 0, w, h, NULL, NULL, wc.hInstance, NULL);
    SetForegroundWindow(win); SetFocus(win); SetCapture(win);
    RAWINPUTDEVICE dev = {1, 2, 0, win};
    RegisterRawInputDevices(&dev, 1, sizeof dev);
    RECT r = {0, 0, w, h}; ClipCursor(&r); ShowCursor(FALSE);
    fprintf(stderr, "rawmouse: ready, screen %dx%d, frame %d ms\n", w, h, frame_ms); fflush(stderr);
    DWORD end = GetTickCount() + seconds * 1000;
    while (GetTickCount() < end) {
        MSG msg;
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        Sleep(frame_ms);
    }
    POINT p; GetCursorPos(&p);
    fprintf(stderr, "rawmouse: total x %ld y %ld from %ld raw events (%ld absolute), %ld WM_MOUSEMOVE, cursor ends at %ld,%ld\n",
            sum_x, sum_y, raw_events, abs_events, move_msgs, p.x, p.y);
    fflush(stderr);
    return 0;
}
