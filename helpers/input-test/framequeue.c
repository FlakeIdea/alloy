/* framequeue.exe: asks Direct3D 11 for 1, 2 and 5 queued frames (IDXGIDevice1::SetMaximumFrameLatency) and prints what
   the device then reports. With Alloy's Frame queue setting at N, a game asking for fewer frames should get them and
   one asking for more should get N. Build: x86_64-w64-mingw32-gcc -O2 -o framequeue.exe framequeue.c -ld3d11 -ldxguid */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>
int main(void) {
  ID3D11Device *dev = NULL; IDXGIDevice1 *dx = NULL; UINT asks[] = {1, 2, 5}, got = 0;
  HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &dev, NULL, NULL);
  if (FAILED(hr)) { printf("framequeue: no device (0x%08lx)\n", hr); return 1; }
  if (FAILED(ID3D11Device_QueryInterface(dev, &IID_IDXGIDevice1, (void **)&dx))) { printf("framequeue: no IDXGIDevice1\n"); return 1; }
  IDXGIDevice1_GetMaximumFrameLatency(dx, &got); printf("framequeue: at start %u\n", got);
  for (int i = 0; i < 3; i++) {
    IDXGIDevice1_SetMaximumFrameLatency(dx, asks[i]); IDXGIDevice1_GetMaximumFrameLatency(dx, &got);
    printf("framequeue: asked %u, got %u\n", asks[i], got);
  }
  return 0;
}
