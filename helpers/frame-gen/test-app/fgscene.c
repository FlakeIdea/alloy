// fgscene.exe: a small Windows test scene for Alloy's graphics checks. GPL-3.0, part of Alloy.
//
//   fgscene.exe d3d11|d3d12 <fps cap> <seconds> <result file>
//
// It draws, with copies and clears only (no shaders), a scrolling noise background, a white square
// moving left to right, and a static red bar at the top left (a stand-in for a game's HUD). It caps
// itself to the given frame rate, presents with vsync, and writes the device it got and the frame
// rate it reached to the result file. It is built from this source for tests and never shipped.
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS
#define INITGUID
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <d3d11.h>
#include <d3d12.h>
#include <dxgi1_4.h>

#define W 1280
#define H 720
#define SQ 80

static FILE *out;
static void say(const char *fmt, ...) {
    va_list a; va_start(a, fmt); vfprintf(stdout, fmt, a); va_end(a); fflush(stdout);
    if (out) { va_start(a, fmt); vfprintf(out, fmt, a); va_end(a); fflush(out); }
}

static LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProcW(h, m, w, l);
}

static HWND makeWindow(const wchar_t *title) {
    WNDCLASSW c = {0}; c.lpfnWndProc = proc; c.hInstance = GetModuleHandleW(NULL); c.lpszClassName = L"fgscene";
    c.hCursor = LoadCursor(NULL, IDC_ARROW); RegisterClassW(&c);
    RECT r = {0, 0, W, H}; AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW, FALSE);
    HWND h = CreateWindowW(L"fgscene", title, WS_OVERLAPPEDWINDOW | WS_VISIBLE, 40, 40, r.right - r.left, r.bottom - r.top,
                           NULL, NULL, c.hInstance, NULL);
    return h;
}

static BOOL pump(void) {
    MSG m; while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) { if (m.message == WM_QUIT) return FALSE; TranslateMessage(&m); DispatchMessageW(&m); }
    return TRUE;
}

static double now(void) { static LARGE_INTEGER f; LARGE_INTEGER c; if (!f.QuadPart) QueryPerformanceFrequency(&f); QueryPerformanceCounter(&c); return (double)c.QuadPart / f.QuadPart; }

// Noise twice the window's width, so the background can scroll by copying a moving window of it.
static unsigned *noise(void) {
    unsigned *p = malloc(sizeof(unsigned) * W * 2 * H), s = 12345;
    for (int y = 0; y < H; y++) for (int x = 0; x < W * 2; x++) {
        int bx = (x % W) / 16, by = y / 16; s = (unsigned)(bx * 73856093u ^ by * 19349663u); s ^= s >> 13; s *= 0x5bd1e995u; s ^= s >> 15;
        unsigned v = 60 + (s & 0x7f); p[y * W * 2 + x] = 0xff000000u | v << 16 | (v / 2 + 40) << 8 | (255 - v);
    }
    return p;
}

static void pace(double start, int frame, int fps) {
    double target = start + (double)(frame + 1) / fps;
    for (;;) { double left = target - now(); if (left <= 0) break; if (left > 0.002) Sleep((DWORD)((left - 0.0015) * 1000)); }
}

static int runD3D11(HWND hwnd, int fps, int seconds) {
    DXGI_SWAP_CHAIN_DESC sd = {0};
    sd.BufferDesc.Width = W; sd.BufferDesc.Height = H; sd.BufferDesc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    sd.SampleDesc.Count = 1; sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; sd.BufferCount = 2;
    sd.OutputWindow = hwnd; sd.Windowed = TRUE; sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    ID3D11Device *dev; ID3D11DeviceContext *ctx; IDXGISwapChain *sc; D3D_FEATURE_LEVEL fl;
    HRESULT hr = D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &sd, &sc, &dev, &fl, &ctx);
    if (FAILED(hr)) { say("d3d11: create failed 0x%08lx\n", hr); return 1; }
    say("d3d11: device created, feature level 0x%x\n", fl);
    unsigned *bg = noise();
    D3D11_TEXTURE2D_DESC td = {0}; td.Width = W * 2; td.Height = H; td.MipLevels = 1; td.ArraySize = 1; td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1; td.Usage = D3D11_USAGE_DEFAULT;
    D3D11_SUBRESOURCE_DATA init = { bg, W * 2 * 4, 0 };
    ID3D11Texture2D *bgTex, *white, *red; ID3D11Device_CreateTexture2D(dev, &td, &init, &bgTex);
    unsigned *px = malloc(SQ * SQ * 4); for (int i = 0; i < SQ * SQ; i++) px[i] = 0xffffffffu;
    td.Width = SQ; td.Height = SQ; init.pSysMem = px; init.SysMemPitch = SQ * 4; ID3D11Device_CreateTexture2D(dev, &td, &init, &white);
    for (int i = 0; i < SQ * SQ; i++) px[i] = 0xffe02020u;
    td.Width = SQ; td.Height = 24; ID3D11Device_CreateTexture2D(dev, &td, &init, &red);
    ID3D11Texture2D *back; IDXGISwapChain_GetBuffer(sc, 0, &IID_ID3D11Texture2D, (void **)&back);
    double start = now(); int frames = 0;
    while (pump() && now() - start < seconds) {
        double t = now() - start;
        D3D11_BOX b = { (UINT)(t * 120) % W, 0, 0, (UINT)(t * 120) % W + W, H, 1 };
        ID3D11DeviceContext_CopySubresourceRegion(ctx, (ID3D11Resource *)back, 0, 0, 0, 0, (ID3D11Resource *)bgTex, 0, &b);
        UINT x = 40 + (UINT)(t * 300) % (W - SQ - 80);
        ID3D11DeviceContext_CopySubresourceRegion(ctx, (ID3D11Resource *)back, 0, x, H / 2 - SQ / 2, 0, (ID3D11Resource *)white, 0, NULL);
        for (int i = 0; i < 3; i++)
            ID3D11DeviceContext_CopySubresourceRegion(ctx, (ID3D11Resource *)back, 0, 20 + i * SQ, 20, 0, (ID3D11Resource *)red, 0, NULL);
        IDXGISwapChain_Present(sc, 1, 0);
        pace(start, frames, fps); frames++;
    }
    say("d3d11: %d frames in %.1f s = %.1f fps (cap %d)\n", frames, now() - start, frames / (now() - start), fps);
    return 0;
}

static int runD3D12(HWND hwnd, int fps, int seconds) {
    ID3D12Device *dev; HRESULT hr = D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&dev);
    if (FAILED(hr)) { say("d3d12: create failed 0x%08lx\n", hr); return 1; }
    D3D12_FEATURE_DATA_FEATURE_LEVELS fls = {0}; D3D_FEATURE_LEVEL want[] = { D3D_FEATURE_LEVEL_12_2, D3D_FEATURE_LEVEL_12_1, D3D_FEATURE_LEVEL_12_0, D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0 };
    fls.NumFeatureLevels = 5; fls.pFeatureLevelsRequested = want;
    ID3D12Device_CheckFeatureSupport(dev, D3D12_FEATURE_FEATURE_LEVELS, &fls, sizeof fls);
    say("d3d12: device created, max feature level 0x%x\n", fls.MaxSupportedFeatureLevel);
    D3D12_COMMAND_QUEUE_DESC qd = {0}; ID3D12CommandQueue *q; ID3D12Device_CreateCommandQueue(dev, &qd, &IID_ID3D12CommandQueue, (void **)&q);
    IDXGIFactory4 *f; CreateDXGIFactory2(0, &IID_IDXGIFactory4, (void **)&f);
    DXGI_SWAP_CHAIN_DESC1 sd = {0}; sd.Width = W; sd.Height = H; sd.Format = DXGI_FORMAT_B8G8R8A8_UNORM; sd.SampleDesc.Count = 1;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; sd.BufferCount = 2; sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    IDXGISwapChain1 *sc1; hr = IDXGIFactory4_CreateSwapChainForHwnd(f, (IUnknown *)q, hwnd, &sd, NULL, NULL, &sc1);
    if (FAILED(hr)) { say("d3d12: swap chain failed 0x%08lx\n", hr); return 1; }
    IDXGISwapChain3 *sc; IDXGISwapChain1_QueryInterface(sc1, &IID_IDXGISwapChain3, (void **)&sc);
    D3D12_DESCRIPTOR_HEAP_DESC hd = { D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 2, 0, 0 }; ID3D12DescriptorHeap *heap;
    ID3D12Device_CreateDescriptorHeap(dev, &hd, &IID_ID3D12DescriptorHeap, (void **)&heap);
    UINT step = ID3D12Device_GetDescriptorHandleIncrementSize(dev, D3D12_DESCRIPTOR_HEAP_TYPE_RTV);
    D3D12_CPU_DESCRIPTOR_HANDLE base = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(heap), rtv[2];
    ID3D12Resource *buf[2]; ID3D12CommandAllocator *alloc[2]; UINT64 waitFor[2] = {0, 0};
    for (int i = 0; i < 2; i++) {
        IDXGISwapChain3_GetBuffer(sc, i, &IID_ID3D12Resource, (void **)&buf[i]);
        rtv[i].ptr = base.ptr + i * step; ID3D12Device_CreateRenderTargetView(dev, buf[i], NULL, rtv[i]);
        ID3D12Device_CreateCommandAllocator(dev, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&alloc[i]);
    }
    ID3D12GraphicsCommandList *list; ID3D12Device_CreateCommandList(dev, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc[0], NULL, &IID_ID3D12GraphicsCommandList, (void **)&list);
    ID3D12GraphicsCommandList_Close(list);
    ID3D12Fence *fence; UINT64 fv = 0; ID3D12Device_CreateFence(dev, 0, 0, &IID_ID3D12Fence, (void **)&fence);
    HANDLE ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    double start = now(); int frames = 0;
    while (pump() && now() - start < seconds) {
        double t = now() - start; UINT i = IDXGISwapChain3_GetCurrentBackBufferIndex(sc);
        if (ID3D12Fence_GetCompletedValue(fence) < waitFor[i]) { ID3D12Fence_SetEventOnCompletion(fence, waitFor[i], ev); WaitForSingleObject(ev, 2000); }
        ID3D12CommandAllocator_Reset(alloc[i]); ID3D12GraphicsCommandList_Reset(list, alloc[i], NULL);
        D3D12_RESOURCE_BARRIER b = {0}; b.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION; b.Transition.pResource = buf[i];
        b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES; b.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT; b.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET;
        ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
        // Stripes that scroll stand in for a textured background; then the square and the HUD bar.
        float dark[4] = {0.10f, 0.22f, 0.55f, 1}, light[4] = {0.20f, 0.40f, 0.80f, 1}, white[4] = {1, 1, 1, 1}, red[4] = {0.88f, 0.12f, 0.12f, 1};
        ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv[i], dark, 0, NULL);
        D3D12_RECT stripes[24]; int n = 0, off = (int)(t * 120) % 64;
        for (int x = -64 + off; x < W && n < 24; x += 64) { LONG l = x < 0 ? 0 : x; stripes[n++] = (D3D12_RECT){ l, 0, x + 32 > 0 ? x + 32 : 0, H }; }
        ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv[i], light, n, stripes);
        LONG sx = 40 + (LONG)(t * 300) % (W - SQ - 80);
        D3D12_RECT sq = { sx, H / 2 - SQ / 2, sx + SQ, H / 2 + SQ / 2 }, hud = { 20, 20, 20 + 3 * SQ, 44 };
        ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv[i], white, 1, &sq);
        ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv[i], red, 1, &hud);
        b.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET; b.Transition.StateAfter = D3D12_RESOURCE_STATE_PRESENT;
        ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
        ID3D12GraphicsCommandList_Close(list);
        ID3D12CommandQueue_ExecuteCommandLists(q, 1, (ID3D12CommandList **)&list);
        IDXGISwapChain3_Present(sc, 1, 0);
        ID3D12CommandQueue_Signal(q, fence, ++fv); waitFor[i] = fv;
        pace(start, frames, fps); frames++;
    }
    say("d3d12: %d frames in %.1f s = %.1f fps (cap %d)\n", frames, now() - start, frames / (now() - start), fps);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 5) { printf("usage: fgscene d3d11|d3d12 <fps> <seconds> <result file>\n"); return 2; }
    out = fopen(argv[4], "w");
    int fps = atoi(argv[2]), seconds = atoi(argv[3]);
    HWND h = makeWindow(L"Alloy test scene");
    int r = strcmp(argv[1], "d3d12") == 0 ? runD3D12(h, fps, seconds) : runD3D11(h, fps, seconds);
    if (out) fclose(out);
    return r;
}
