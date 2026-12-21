/* What a game's settings menu sees of the screen: the colour depth Wine reports for the desktop, the display modes by
   depth, DXGI's mode list for 8-bit colour (what games list their resolutions from) and whether a 32-bit mode at the
   desktop's size can be set (ChangeDisplaySettingsEx with CDS_TEST). Windows reports a 10-bit desktop as 32 bits per
   pixel; a game that finds no 32-bit modes may crash in its graphics settings (Sekiro, Dark Souls III).

   Build: x86_64-w64-mingw32-gcc -O1 -static displaydepth.c -o displaydepth.exe -ldxgi -luuid
   Prints "RESULT: PASS" when the desktop is 32-bit, DXGI lists the desktop's size and the mode test succeeds. */
#define COBJMACROS
#include <windows.h>
#include <dxgi.h>
#include <stdio.h>

int main(void)
{
    DEVMODEW dm, cur;
    IDXGIFactory1 *factory;
    IDXGIAdapter1 *adapter;
    IDXGIOutput *output;
    DXGI_MODE_DESC *modes;
    UINT n = 0, i, by_depth[5] = {0}, dxgi_count = 0, desktop_in_dxgi = 0;
    LONG test;
    int ok;

    setvbuf(stdout, NULL, _IONBF, 0);
    memset(&cur, 0, sizeof(cur));
    cur.dmSize = sizeof(cur);
    EnumDisplaySettingsW(NULL, ENUM_CURRENT_SETTINGS, &cur);
    printf("desktop: %lux%lu @%lu Hz, %lu bits per pixel\n", cur.dmPelsWidth, cur.dmPelsHeight, cur.dmDisplayFrequency,
           cur.dmBitsPerPel);

    memset(&dm, 0, sizeof(dm));
    dm.dmSize = sizeof(dm);
    while (EnumDisplaySettingsW(NULL, n, &dm))
    {
        switch (dm.dmBitsPerPel)
        {
        case 8: by_depth[0]++; break;
        case 16: by_depth[1]++; break;
        case 30: by_depth[2]++; break;
        case 32: by_depth[3]++; break;
        default: by_depth[4]++; break;
        }
        n++;
    }
    printf("display modes: %u (8-bit %u, 16-bit %u, 30-bit %u, 32-bit %u, other %u)\n", n, by_depth[0], by_depth[1],
           by_depth[2], by_depth[3], by_depth[4]);

    if (FAILED(CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&factory))
            || FAILED(IDXGIFactory1_EnumAdapters1(factory, 0, &adapter))
            || FAILED(IDXGIAdapter1_EnumOutputs(adapter, 0, &output)))
    {
        printf("no DXGI output\n");
        return 1;
    }
    IDXGIOutput_GetDisplayModeList(output, DXGI_FORMAT_R8G8B8A8_UNORM, 0, &dxgi_count, NULL);
    if (dxgi_count && (modes = calloc(dxgi_count, sizeof(*modes))))
    {
        IDXGIOutput_GetDisplayModeList(output, DXGI_FORMAT_R8G8B8A8_UNORM, 0, &dxgi_count, modes);
        for (i = 0; i < dxgi_count; i++)
            if (modes[i].Width == cur.dmPelsWidth && modes[i].Height == cur.dmPelsHeight) desktop_in_dxgi = 1;
        free(modes);
    }
    printf("DXGI modes for R8G8B8A8: %u, desktop size in the list: %s\n", dxgi_count, desktop_in_dxgi ? "yes" : "NO");

    memset(&dm, 0, sizeof(dm));
    dm.dmSize = sizeof(dm);
    dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
    dm.dmPelsWidth = cur.dmPelsWidth;
    dm.dmPelsHeight = cur.dmPelsHeight;
    dm.dmBitsPerPel = 32;
    test = ChangeDisplaySettingsExW(NULL, &dm, NULL, CDS_TEST, NULL);
    printf("32-bit mode at the desktop's size: %ld (%s)\n", test, test == DISP_CHANGE_SUCCESSFUL ? "can be set" : "refused");

    ok = cur.dmBitsPerPel == 32 && dxgi_count && desktop_in_dxgi && test == DISP_CHANGE_SUCCESSFUL;
    printf("RESULT: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
