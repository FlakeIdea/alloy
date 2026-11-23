/* Direct3D 9 draw-call test: 8 layers of quads per frame (375 per layer by default), each quad written into a
 * dynamic vertex buffer with Lock(NOOVERWRITE, DISCARD when it wraps) and drawn on its own, as older games do.
 * Prints the frame rate after a 2 s warm-up and a checksum of frame 60, so builds can be compared pixel for pixel.
 *
 *   d9bench.exe [seconds] [quads per layer]
 */
#include <windows.h>
#include <d3d9.h>
#include <stdio.h>
#include <stdlib.h>

#define LAYERS 8
static int QUADS = 375;

typedef struct { float x, y, z, rhw; DWORD c; } V;

static LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }

int main(int argc, char **argv)
{
    double secs = argc > 1 ? atof(argv[1]) : 8.0;
    if (argc > 2) QUADS = atoi(argv[2]);
    setvbuf(stdout, NULL, _IONBF, 0);

    WNDCLASSA wc = {0};
    wc.lpfnWndProc = wp; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "d9";
    RegisterClassA(&wc);
    HWND hw = CreateWindowA("d9", "d9bench", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, 1280, 720, 0, 0, wc.hInstance, 0);

    IDirect3D9 *d3d = Direct3DCreate9(D3D_SDK_VERSION);
    D3DPRESENT_PARAMETERS pp = {0};
    pp.Windowed = TRUE; pp.SwapEffect = D3DSWAPEFFECT_DISCARD; pp.BackBufferFormat = D3DFMT_X8R8G8B8;
    pp.BackBufferWidth = 1280; pp.BackBufferHeight = 720; pp.hDeviceWindow = hw;
    pp.PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE;
    IDirect3DDevice9 *dev;
    if (!d3d || FAILED(IDirect3D9_CreateDevice(d3d, 0, D3DDEVTYPE_HAL, hw, D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &dev)))
    {
        printf("CreateDevice failed\n");
        return 1;
    }

    const UINT vbquads = 4096;
    IDirect3DVertexBuffer9 *vb;
    if (FAILED(IDirect3DDevice9_CreateVertexBuffer(dev, vbquads * 4 * sizeof(V), D3DUSAGE_DYNAMIC | D3DUSAGE_WRITEONLY,
            D3DFVF_XYZRHW | D3DFVF_DIFFUSE, D3DPOOL_DEFAULT, &vb, 0)))
    {
        printf("CreateVertexBuffer failed\n");
        return 1;
    }
    IDirect3DDevice9_SetFVF(dev, D3DFVF_XYZRHW | D3DFVF_DIFFUSE);
    IDirect3DDevice9_SetStreamSource(dev, 0, vb, 0, sizeof(V));
    IDirect3DDevice9_SetRenderState(dev, D3DRS_LIGHTING, FALSE);
    IDirect3DDevice9_SetRenderState(dev, D3DRS_CULLMODE, D3DCULL_NONE);
    IDirect3DDevice9_SetRenderState(dev, D3DRS_SRCBLEND, D3DBLEND_SRCALPHA);
    IDirect3DDevice9_SetRenderState(dev, D3DRS_DESTBLEND, D3DBLEND_INVSRCALPHA);

    LARGE_INTEGER f, t0, t1;
    QueryPerformanceFrequency(&f);
    UINT pos = 0;
    int frame = 0, counted = 0;
    double start = 0;
    unsigned long long sum = 0;
    QueryPerformanceCounter(&t0);
    for (;;)
    {
        MSG msg;
        while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
        IDirect3DDevice9_Clear(dev, 0, 0, D3DCLEAR_TARGET, 0xff102030, 1.0f, 0);
        IDirect3DDevice9_BeginScene(dev);
        for (int l = 0; l < LAYERS; l++)
        {
            IDirect3DDevice9_SetRenderState(dev, D3DRS_ALPHABLENDENABLE, l & 1);
            for (int q = 0; q < QUADS; q++)
            {
                DWORD flags = D3DLOCK_NOOVERWRITE;
                V *v;
                if (pos + 1 > vbquads) { pos = 0; flags = D3DLOCK_DISCARD; }
                if (FAILED(IDirect3DVertexBuffer9_Lock(vb, pos * 4 * sizeof(V), 4 * sizeof(V), (void **)&v, flags)) || !v)
                {
                    printf("Lock failed\n");
                    return 1;
                }
                float x = (float)((q * 37 + l * 101) % 1240), y = (float)((q * 53 + l * 67) % 680), s = 40;
                DWORD c = 0x80000000u | ((q * 2654435761u + l * 40503u) & 0xffffff);
                v[0] = (V){x, y, 0.5f, 1, c};     v[1] = (V){x + s, y, 0.5f, 1, c};
                v[2] = (V){x, y + s, 0.5f, 1, c}; v[3] = (V){x + s, y + s, 0.5f, 1, c};
                IDirect3DVertexBuffer9_Unlock(vb);
                IDirect3DDevice9_DrawPrimitive(dev, D3DPT_TRIANGLESTRIP, pos * 4, 2);
                pos++;
            }
        }
        IDirect3DDevice9_EndScene(dev);
        if (frame == 60)
        {
            IDirect3DSurface9 *bb, *sys;
            D3DLOCKED_RECT lr;
            IDirect3DDevice9_GetBackBuffer(dev, 0, 0, D3DBACKBUFFER_TYPE_MONO, &bb);
            IDirect3DDevice9_CreateOffscreenPlainSurface(dev, 1280, 720, D3DFMT_X8R8G8B8, D3DPOOL_SYSTEMMEM, &sys, 0);
            IDirect3DDevice9_GetRenderTargetData(dev, bb, sys);
            IDirect3DSurface9_LockRect(sys, &lr, 0, D3DLOCK_READONLY);
            for (int y = 0; y < 720; y++)
            {
                DWORD *row = (DWORD *)((BYTE *)lr.pBits + y * lr.Pitch);
                for (int x = 0; x < 1280; x++) sum = sum * 1099511628211ull + (row[x] & 0xffffff);
            }
            IDirect3DSurface9_UnlockRect(sys);
            IDirect3DSurface9_Release(sys);
            IDirect3DSurface9_Release(bb);
        }
        IDirect3DDevice9_Present(dev, 0, 0, 0, 0);
        frame++;
        QueryPerformanceCounter(&t1);
        double now = (double)(t1.QuadPart - t0.QuadPart) / f.QuadPart;
        if (now < 2.0) continue; /* warm-up */
        if (!counted) { start = now; counted = frame; }
        if (now - start >= secs)
        {
            printf("%s-bit, %d draws: %.1f fps over %.1f s, frame 60 checksum %016llx\n",
                   sizeof(void *) == 4 ? "32" : "64", LAYERS * QUADS, (frame - counted) / (now - start), now - start, sum);
            break;
        }
    }
    return 0;
}
