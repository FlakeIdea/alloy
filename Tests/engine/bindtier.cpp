// DirectX 12 resource binding tier (Alloy fix 95, Satisfactory "crashed when starting").
// Unreal Engine 5.6 stops at start with "GGlobalResourceDescriptorHeapSize <= MaximumResourceHeapSize" when a device
// reports tier 2: tier 2 caps a shader-visible descriptor heap at 1,000,000. Every current PC GPU and D3DMetal report
// tier 3. Checks, at the engine's default settings: tier 3, and shader-visible heaps past the tier 2 cap.
// Build: x86_64-w64-mingw32-g++ -O1 -static -o bindtier.exe bindtier.cpp -ldxguid
// Prints "RESULT: PASS" or "RESULT: FAIL".
#include <windows.h>
#include <d3d12.h>
#include <cstdio>
#include <initializer_list>

typedef HRESULT(WINAPI *CreateDeviceFn)(IUnknown *, D3D_FEATURE_LEVEL, REFIID, void **);
static bool failed;

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  auto create = d3d12 ? (CreateDeviceFn)GetProcAddress(d3d12, "D3D12CreateDevice") : nullptr;
  ID3D12Device *device = nullptr;
  if (!create || FAILED(create(nullptr, D3D_FEATURE_LEVEL_11_0, __uuidof(ID3D12Device), (void **)&device))) {
    printf("FAILED: no DirectX 12 device\nRESULT: FAIL\n");
    return 1;
  }
  D3D12_FEATURE_DATA_D3D12_OPTIONS options = {};
  HRESULT hr = device->CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS, &options, sizeof(options));
  printf("options: 0x%08lx, resource binding tier %d, tiled resources tier %d\n", (unsigned long)hr,
         (int)options.ResourceBindingTier, (int)options.TiledResourcesTier);
  if (FAILED(hr) || options.ResourceBindingTier != D3D12_RESOURCE_BINDING_TIER_3) {
    printf("FAILED: not tier 3\n");
    failed = true;
  }
  D3D12_FEATURE_DATA_SHADER_MODEL model = {D3D_SHADER_MODEL_6_6};
  hr = device->CheckFeatureSupport(D3D12_FEATURE_SHADER_MODEL, &model, sizeof(model));
  printf("highest shader model offered: 0x%x (0x%08lx)\n", (unsigned)model.HighestShaderModel, (unsigned long)hr);

  // The tier 2 cap, just past it, and what a big Unreal Engine 5 game may ask for.
  for (UINT count : {1000000u, 1000001u, 2000000u}) {
    D3D12_DESCRIPTOR_HEAP_DESC desc = {D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, count,
                                       D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE, 0};
    ID3D12DescriptorHeap *heap = nullptr;
    hr = device->CreateDescriptorHeap(&desc, __uuidof(ID3D12DescriptorHeap), (void **)&heap);
    printf("shader-visible heap of %u descriptors: 0x%08lx\n", count, (unsigned long)hr);
    if (FAILED(hr)) {
      printf("FAILED: heap refused\n");
      failed = true;
    } else {
      // Write a descriptor at the very end: the heap must really be that big.
      D3D12_CPU_DESCRIPTOR_HANDLE last = heap->GetCPUDescriptorHandleForHeapStart();
      last.ptr += (SIZE_T)(count - 1) * device->GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV);
      D3D12_SHADER_RESOURCE_VIEW_DESC srv = {};
      srv.Format = DXGI_FORMAT_R32_FLOAT;
      srv.ViewDimension = D3D12_SRV_DIMENSION_BUFFER;
      srv.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING;
      srv.Buffer.NumElements = 1;
      device->CreateShaderResourceView(nullptr, &srv, last);
      heap->Release();
    }
  }
  // Copies between two big heaps, past the old 1,048,575 limit: the engine finds both heaps from the handles alone.
  {
    const UINT count = 2000000, at = count - 7;
    D3D12_DESCRIPTOR_HEAP_DESC staging = {D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, count, D3D12_DESCRIPTOR_HEAP_FLAG_NONE, 0};
    D3D12_DESCRIPTOR_HEAP_DESC visible = {D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, count,
                                          D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE, 0};
    ID3D12DescriptorHeap *from = nullptr, *to = nullptr;
    HRESULT a = device->CreateDescriptorHeap(&staging, __uuidof(ID3D12DescriptorHeap), (void **)&from);
    HRESULT b = device->CreateDescriptorHeap(&visible, __uuidof(ID3D12DescriptorHeap), (void **)&to);
    printf("two heaps of %u (CPU-only, shader-visible): 0x%08lx 0x%08lx\n", count, (unsigned long)a, (unsigned long)b);
    if (FAILED(a) || FAILED(b)) {
      printf("FAILED: heaps refused\n");
      failed = true;
    } else {
      UINT step = device->GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV);
      D3D12_CPU_DESCRIPTOR_HANDLE src = from->GetCPUDescriptorHandleForHeapStart();
      D3D12_CPU_DESCRIPTOR_HANDLE dst = to->GetCPUDescriptorHandleForHeapStart();
      if (src.ptr == dst.ptr) {
        printf("FAILED: both heaps start at the same handle\n");
        failed = true;
      }
      src.ptr += (SIZE_T)at * step;
      dst.ptr += (SIZE_T)at * step;
      D3D12_SHADER_RESOURCE_VIEW_DESC srv = {};
      srv.Format = DXGI_FORMAT_R32_FLOAT;
      srv.ViewDimension = D3D12_SRV_DIMENSION_BUFFER;
      srv.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING;
      srv.Buffer.NumElements = 1;
      device->CreateShaderResourceView(nullptr, &srv, src);
      device->CopyDescriptorsSimple(1, dst, src, D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV);
      UINT sizes = 4;
      D3D12_CPU_DESCRIPTOR_HANDLE first = src;
      device->CopyDescriptors(1, &dst, &sizes, 1, &first, &sizes, D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV);
      printf("copied descriptors at %u between the heaps\n", at);
    }
    if (from) from->Release();
    if (to) to->Release();
  }
  // Render target and sampler heaps use the same handles.
  {
    D3D12_DESCRIPTOR_HEAP_DESC rtv = {D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 64, D3D12_DESCRIPTOR_HEAP_FLAG_NONE, 0};
    D3D12_DESCRIPTOR_HEAP_DESC sampler = {D3D12_DESCRIPTOR_HEAP_TYPE_SAMPLER, 2048, D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE, 0};
    ID3D12DescriptorHeap *r = nullptr, *s = nullptr;
    HRESULT a = device->CreateDescriptorHeap(&rtv, __uuidof(ID3D12DescriptorHeap), (void **)&r);
    HRESULT b = device->CreateDescriptorHeap(&sampler, __uuidof(ID3D12DescriptorHeap), (void **)&s);
    printf("render target heap: 0x%08lx, sampler heap: 0x%08lx\n", (unsigned long)a, (unsigned long)b);
    if (FAILED(a) || FAILED(b)) {
      printf("FAILED: small heaps refused\n");
      failed = true;
    } else {
      D3D12_SAMPLER_DESC desc = {};
      desc.Filter = D3D12_FILTER_MIN_MAG_MIP_LINEAR;
      desc.AddressU = desc.AddressV = desc.AddressW = D3D12_TEXTURE_ADDRESS_MODE_WRAP;
      desc.MaxLOD = D3D12_FLOAT32_MAX;
      D3D12_CPU_DESCRIPTOR_HANDLE last = s->GetCPUDescriptorHandleForHeapStart();
      last.ptr += 2047 * (SIZE_T)device->GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_SAMPLER);
      device->CreateSampler(&desc, last);
      printf("sampler written at 2047\n");
    }
    if (r) r->Release();
    if (s) s->Release();
  }
  device->Release();
  printf("RESULT: %s\n", failed ? "FAIL" : "PASS");
  return failed ? 1 : 0;
}
