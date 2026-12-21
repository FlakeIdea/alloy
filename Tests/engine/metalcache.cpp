// The engine gives each game its own Metal shader cache folder ("dxmt/<exe>/com.apple.metal" in the user's cache
// folder), so games don't push each other's compiled shaders out of one shared cache. Metal takes that folder only
// before it has started in the process; the engine asks for it when dxgi.dll loads. Many games and launchers open a
// window or look at the displays first and load Direct3D later, and Wine's display code starts Metal; then the engine
// logs "Failed to set Metal cache path, fallback to system default" (seen in about a quarter of the reports).
//
// Run with an argument to choose what happens before Direct3D loads:
//   (none)     Direct3D first (the engine's own tests all do this)
//   display    the program lists the displays first
//   window     the program opens a hidden window first
// Prints "RESULT: device made" when the device was made. The suite passes the run only when the output also lacks the
// engine's "Failed to set Metal cache path" line.
#include <windows.h>
#include <d3d11.h>
#include <cstdio>
#include <cstring>

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  return DefWindowProcW(window, message, wparam, lparam);
}

static BOOL CALLBACK count_monitor(HMONITOR, HDC, LPRECT, LPARAM count) {
  ++*(int *)count;
  return TRUE;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  if (!strcmp(mode, "display") || !strcmp(mode, "window")) {
    DISPLAY_DEVICEW device = {};
    device.cb = sizeof(device);
    int adapters = 0, monitors = 0;
    while (EnumDisplayDevicesW(nullptr, adapters, &device, 0))
      adapters++;
    EnumDisplayMonitors(nullptr, nullptr, count_monitor, (LPARAM)&monitors);
    printf("displays listed first: %d adapters, %d monitors\n", adapters, monitors);
  }
  HWND window = nullptr;
  if (!strcmp(mode, "window")) {
    WNDCLASSW window_class = {};
    window_class.lpfnWndProc = window_proc;
    window_class.hInstance = GetModuleHandleW(nullptr);
    window_class.lpszClassName = L"metalcache";
    RegisterClassW(&window_class);
    // Never shown: a hidden window is enough for Wine to set up its display side.
    window = CreateWindowExW(0, L"metalcache", L"metalcache", WS_OVERLAPPEDWINDOW, 0, 0, 64, 64, nullptr, nullptr,
                             window_class.hInstance, nullptr);
    MSG message;
    for (int i = 0; i < 20; i++) {
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE))
        DispatchMessageW(&message);
      Sleep(10);
    }
    printf("hidden window opened first: %s\n", window ? "yes" : "no");
  }
  fflush(stdout);

  HMODULE d3d11 = LoadLibraryW(L"d3d11.dll");
  auto create = d3d11 ? (PFN_D3D11_CREATE_DEVICE)GetProcAddress(d3d11, "D3D11CreateDevice") : nullptr;
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  HRESULT hr = create ? create(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &device,
                               nullptr, &context)
                      : E_FAIL;
  if (FAILED(hr) || !device) {
    printf("RESULT: FAIL (no device, 0x%08lx)\n", (unsigned long)hr);
    return 1;
  }
  printf("RESULT: device made\n");
  context->Release();
  device->Release();
  if (window)
    DestroyWindow(window);
  return 0;
}
