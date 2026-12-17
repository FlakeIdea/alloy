/* Alloy test tool: a 2D DirectDraw program like late-90s games (Red Alert 2): exclusive fullscreen at 800x600x16,
 * a primary surface with one back buffer, coloured bars drawn by locking the back buffer, then Flip. Runs ~8 s.
 * Writes which ddraw.dll was loaded and each step's result to ddraw-test.txt beside itself. */
#include <windows.h>
#include <ddraw.h>
#include <stdio.h>

static FILE *out;
static LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmd, int show) {
    char path[MAX_PATH]; GetModuleFileNameA(NULL, path, MAX_PATH);
    strcpy(strrchr(path, '\\') + 1, "ddraw-test.txt");
    out = fopen(path, "w");
    WNDCLASSA wc = {0}; wc.lpfnWndProc = proc; wc.hInstance = inst; wc.lpszClassName = "ddtest";
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    RegisterClassA(&wc);
    HWND wnd = CreateWindowExA(WS_EX_TOPMOST, "ddtest", "DirectDraw test", WS_POPUP | WS_VISIBLE, 0, 0,
                               GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN), NULL, NULL, inst, NULL);
    LPDIRECTDRAW dd = NULL;
    HRESULT hr = DirectDrawCreate(NULL, &dd, NULL);
    HMODULE m = GetModuleHandleA("ddraw.dll"); char mod[MAX_PATH] = "?"; if (m) GetModuleFileNameA(m, mod, MAX_PATH);
    fprintf(out, "DirectDrawCreate %08lx module %s\n", hr, mod);
    if (FAILED(hr)) return 1;
    hr = IDirectDraw_SetCooperativeLevel(dd, wnd, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN); fprintf(out, "SetCooperativeLevel %08lx\n", hr);
    hr = IDirectDraw_SetDisplayMode(dd, 800, 600, 16); fprintf(out, "SetDisplayMode %08lx\n", hr);
    DDSURFACEDESC sd = {0}; sd.dwSize = sizeof(sd); sd.dwFlags = DDSD_CAPS | DDSD_BACKBUFFERCOUNT;
    sd.ddsCaps.dwCaps = DDSCAPS_PRIMARYSURFACE | DDSCAPS_FLIP | DDSCAPS_COMPLEX; sd.dwBackBufferCount = 1;
    LPDIRECTDRAWSURFACE primary = NULL, back = NULL;
    hr = IDirectDraw_CreateSurface(dd, &sd, &primary, NULL); fprintf(out, "CreateSurface %08lx\n", hr);
    if (FAILED(hr)) return 1;
    DDSCAPS caps = { DDSCAPS_BACKBUFFER };
    hr = IDirectDrawSurface_GetAttachedSurface(primary, &caps, &back); fprintf(out, "GetAttachedSurface %08lx\n", hr);
    DWORD start = GetTickCount(); int frames = 0, flipFail = 0;
    static const WORD colours[] = { 0xF800, 0x07E0, 0x001F, 0xFFE0, 0xFFFF, 0x0000, 0xF81F, 0x07FF };
    while (GetTickCount() - start < 8000) {
        MSG msg; while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        DDSURFACEDESC ld = {0}; ld.dwSize = sizeof(ld);
        if (SUCCEEDED(IDirectDrawSurface_Lock(back, NULL, &ld, DDLOCK_WAIT, NULL))) {
            int shift = (frames / 4) % 100;
            for (DWORD y = 0; y < ld.dwHeight; y++) {
                WORD *row = (WORD *)((BYTE *)ld.lpSurface + y * ld.lPitch);
                for (DWORD x = 0; x < ld.dwWidth; x++) row[x] = colours[((x + shift) / 100) % 8];
            }
            IDirectDrawSurface_Unlock(back, NULL);
        }
        if (FAILED(IDirectDrawSurface_Flip(primary, NULL, DDFLIP_WAIT))) flipFail++;
        frames++;
    }
    fprintf(out, "frames %d flipFailures %d\n", frames, flipFail);
    fclose(out);
    IDirectDraw_RestoreDisplayMode(dd);
    return 0;
}
