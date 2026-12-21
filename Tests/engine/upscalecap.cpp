// With Upscaling (MetalFX spatial, run with alloyctl --metalfx 3), the engine makes the picture the chosen factor
// times the game's size, but never larger than the largest display, whose pixels Alloy passes in DXMT_CONFIG
// (d3d11.metalSpatialMaxWidth/Height). A lowered factor is logged once per size:
//   MetalFX upscaling: 2.25x for a 1600x1000 picture (3x capped at the display's 3600x2338)
// This program presents a 1600x1000 swapchain (capped on any display under 4800x3000), resizes it to 640x400 (3x fits
// any display of at least 1920x1200, so not capped) and presents again, in a hidden window. The suite checks the log:
// the first size capped, the second not. Prints "RESULT: presented" when every call succeeded.
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <cstdio>

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  return DefWindowProcW(window, message, wparam, lparam);
}

static bool present_frames(IDXGISwapChain *swapchain, ID3D11Device *device, ID3D11DeviceContext *context,
                           const float color[4]) {
  for (int i = 0; i < 3; i++) {
    ID3D11Texture2D *backbuffer = nullptr;
    if (FAILED(swapchain->GetBuffer(0, __uuidof(ID3D11Texture2D), (void **)&backbuffer)))
      return false;
    ID3D11RenderTargetView *view = nullptr;
    HRESULT hr = device->CreateRenderTargetView(backbuffer, nullptr, &view);
    backbuffer->Release();
    if (FAILED(hr))
      return false;
    context->ClearRenderTargetView(view, color);
    view->Release();
    if (FAILED(swapchain->Present(0, 0)))
      return false;
  }
  return true;
}

int main() {
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = window_proc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.lpszClassName = L"upscalecap";
  RegisterClassW(&window_class);
  // Never shown: the swapchain doesn't need the window on screen.
  HWND window = CreateWindowExW(0, L"upscalecap", L"upscalecap", WS_OVERLAPPEDWINDOW, 0, 0, 1600, 1000, nullptr,
                                nullptr, window_class.hInstance, nullptr);
  if (!window) {
    printf("RESULT: FAIL (no window)\n");
    return 1;
  }

  DXGI_SWAP_CHAIN_DESC desc = {};
  desc.BufferDesc.Width = 1600;
  desc.BufferDesc.Height = 1000;
  desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  desc.BufferCount = 2;
  desc.OutputWindow = window;
  desc.Windowed = TRUE;
  desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;

  IDXGISwapChain *swapchain = nullptr;
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  HRESULT hr = D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
                                             D3D11_SDK_VERSION, &desc, &swapchain, &device, nullptr, &context);
  if (FAILED(hr)) {
    printf("RESULT: FAIL (no device or swapchain, 0x%08lx)\n", (unsigned long)hr);
    return 1;
  }
  const float blue[4] = {0.0f, 0.25f, 1.0f, 1.0f}, green[4] = {0.0f, 0.75f, 0.25f, 1.0f};
  bool ok = present_frames(swapchain, device, context, blue);
  printf("1600x1000 presented: %s\n", ok ? "yes" : "no");
  hr = swapchain->ResizeBuffers(0, 640, 400, DXGI_FORMAT_UNKNOWN, 0);
  bool resized = SUCCEEDED(hr) && present_frames(swapchain, device, context, green);
  printf("640x400 presented: %s\n", resized ? "yes" : "no");
  context->Release();
  device->Release();
  swapchain->Release();
  DestroyWindow(window);
  printf(ok && resized ? "RESULT: presented\n" : "RESULT: FAIL (a present or resize failed)\n");
  return ok && resized ? 0 : 1;
}
