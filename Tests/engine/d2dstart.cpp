// A program that starts Direct2D the way a store launcher does: a Direct3D 10.1 device with BGRA support (what
// d2d1 asks for), then a Direct2D window target and one cleared frame. Either may be refused by the graphics
// backend; what must never happen is the process stopping inside the call (on D3DMetal the engine's d3d10core
// reached "unimplemented function D3D11.DLL.D3D11CoreCreateDevice" and the Rockstar Games Launcher died there).
// Prints RESULT: PASS when every call returned.
#include <windows.h>
#include <d3d10_1.h>
#include <d2d1.h>
#include <stdio.h>

int main() {
    setvbuf(stdout, nullptr, _IONBF, 0);
    ID3D10Device1 *dev = nullptr;
    typedef HRESULT (WINAPI *Create1)(IDXGIAdapter *, D3D10_DRIVER_TYPE, HMODULE, UINT, D3D10_FEATURE_LEVEL1, UINT, ID3D10Device1 **);
    Create1 create = (Create1)(void *)GetProcAddress(LoadLibraryA("d3d10_1.dll"), "D3D10CreateDevice1");
    HRESULT hr = create ? create(nullptr, D3D10_DRIVER_TYPE_HARDWARE, nullptr, D3D10_CREATE_DEVICE_BGRA_SUPPORT,
                                 D3D10_FEATURE_LEVEL_10_0, D3D10_1_SDK_VERSION, &dev) : E_NOINTERFACE;
    printf("D3D10CreateDevice1 hr=0x%08lx device=%s\n", (unsigned long)hr, dev ? "yes" : "no");
    if (dev) dev->Release();

    ID2D1Factory *factory = nullptr;
    hr = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, __uuidof(ID2D1Factory), nullptr, (void **)&factory);
    printf("D2D1CreateFactory hr=0x%08lx\n", (unsigned long)hr);
    if (factory) {
        HWND wnd = CreateWindowExA(0, "STATIC", "d2dstart", WS_OVERLAPPEDWINDOW, 0, 0, 320, 240, nullptr, nullptr, nullptr, nullptr);
        ID2D1HwndRenderTarget *rt = nullptr;
        hr = factory->CreateHwndRenderTarget(D2D1::RenderTargetProperties(),
                                             D2D1::HwndRenderTargetProperties(wnd, D2D1::SizeU(320, 240)), &rt);
        printf("CreateHwndRenderTarget hr=0x%08lx target=%s\n", (unsigned long)hr, rt ? "yes" : "no");
        if (rt) {
            rt->BeginDraw(); rt->Clear(D2D1::ColorF(0.1f, 0.2f, 0.3f)); hr = rt->EndDraw();
            printf("EndDraw hr=0x%08lx\n", (unsigned long)hr);
            rt->Release();
        }
        factory->Release();
        DestroyWindow(wnd);
    }
    printf("RESULT: PASS\n");
    return 0;
}
