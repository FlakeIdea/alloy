// Alloy engine test: DirectX 12 copies from a depth texture into a colour one. Direct3D 12 copies D16_UNORM into
// R16_UINT and D32_FLOAT into R32_FLOAT (same format family; Cyberpunk 2077 copies its depth into R16_UINT). Metal
// copies texture to texture only between equal formats and can't view depth as colour: its validation layer refused
// 286 such copies at Cyberpunk's title ("Depth16Unorm source must equal R16Uint destination"), so what landed was
// not promised. Clears 64x64 depth textures (D16_UNORM to 0.25, D32_FLOAT to 0.75; typed, and typeless as games make
// them, R16_TYPELESS/R32_TYPELESS seen through a depth view), copies each into a colour texture, typed or typeless
// (CopyTextureRegion, whole subresource, or CopyResource), reads those back and checks the values (16383 or 16384,
// and 0.75).
// Run it under Metal's validation layer as well: there must be no "Copy From Texture Validation".
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o depthcopy12.exe depthcopy12.cpp -ldxguid
#include <windows.h>
#include <d3d12.h>
#include <cstdio>
#include <cstring>
#include <cmath>

typedef HRESULT(WINAPI *CreateDeviceFn)(IUnknown *, D3D_FEATURE_LEVEL, REFIID, void **);
static ID3D12Device *dev;
static ID3D12CommandQueue *queue;
static ID3D12CommandAllocator *allocator;
static ID3D12GraphicsCommandList *list;
static ID3D12Fence *fence;
static UINT64 fence_value;
static HANDLE fence_event;

static void wait_idle() {
  queue->Signal(fence, ++fence_value);
  if (fence->GetCompletedValue() < fence_value) {
    fence->SetEventOnCompletion(fence_value, fence_event);
    WaitForSingleObject(fence_event, 10000);
  }
}

static void barrier(ID3D12Resource *r, D3D12_RESOURCE_STATES from, D3D12_RESOURCE_STATES to) {
  D3D12_RESOURCE_BARRIER b = {};
  b.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
  b.Transition.pResource = r;
  b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
  b.Transition.StateBefore = from;
  b.Transition.StateAfter = to;
  list->ResourceBarrier(1, &b);
}

static ID3D12Resource *make_texture(DXGI_FORMAT format, D3D12_RESOURCE_FLAGS flags, D3D12_RESOURCE_STATES state,
                                    const D3D12_CLEAR_VALUE *clear) {
  D3D12_HEAP_PROPERTIES heap = {D3D12_HEAP_TYPE_DEFAULT};
  D3D12_RESOURCE_DESC d = {};
  d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
  d.Width = d.Height = 64;
  d.DepthOrArraySize = d.MipLevels = 1;
  d.Format = format;
  d.SampleDesc.Count = 1;
  d.Layout = D3D12_TEXTURE_LAYOUT_UNKNOWN;
  d.Flags = flags;
  ID3D12Resource *r = nullptr;
  dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &d, state, clear, __uuidof(ID3D12Resource), (void **)&r);
  return r;
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  auto create = d3d12 ? (CreateDeviceFn)GetProcAddress(d3d12, "D3D12CreateDevice") : nullptr;
  if (!create || FAILED(create(nullptr, D3D_FEATURE_LEVEL_11_0, __uuidof(ID3D12Device), (void **)&dev))) {
    printf("FAILED: no DirectX 12 device\nRESULT: FAIL\n");
    return 1;
  }
  D3D12_COMMAND_QUEUE_DESC qd = {D3D12_COMMAND_LIST_TYPE_DIRECT};
  dev->CreateCommandQueue(&qd, __uuidof(ID3D12CommandQueue), (void **)&queue);
  dev->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, __uuidof(ID3D12CommandAllocator), (void **)&allocator);
  dev->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator, nullptr, __uuidof(ID3D12GraphicsCommandList),
                         (void **)&list);
  dev->CreateFence(0, D3D12_FENCE_FLAG_NONE, __uuidof(ID3D12Fence), (void **)&fence);
  fence_event = CreateEventA(nullptr, FALSE, FALSE, nullptr);
  D3D12_DESCRIPTOR_HEAP_DESC hd = {D3D12_DESCRIPTOR_HEAP_TYPE_DSV, 8, D3D12_DESCRIPTOR_HEAP_FLAG_NONE};
  ID3D12DescriptorHeap *dsv_heap = nullptr;
  dev->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void **)&dsv_heap);
  if (!queue || !allocator || !list || !fence || !dsv_heap) {
    printf("FAILED: queue, command list or descriptor heap not made\nRESULT: FAIL\n");
    return 1;
  }

  struct Case {
    const char *name;
    DXGI_FORMAT resource_format, depth_format, colour_resource_format, colour_format;
    bool copy_resource;
    float clear;
    UINT bytes;
    ID3D12Resource *depth, *colour;
  } cases[] = {
      {"D16 -> R16_UINT region", DXGI_FORMAT_D16_UNORM, DXGI_FORMAT_D16_UNORM, DXGI_FORMAT_R16_UINT,
       DXGI_FORMAT_R16_UINT, false, 0.25f, 2},
      {"R16 typeless, region", DXGI_FORMAT_R16_TYPELESS, DXGI_FORMAT_D16_UNORM, DXGI_FORMAT_R16_TYPELESS,
       DXGI_FORMAT_R16_UINT, false, 0.25f, 2},
      {"R16 typeless, resource", DXGI_FORMAT_R16_TYPELESS, DXGI_FORMAT_D16_UNORM, DXGI_FORMAT_R16_TYPELESS,
       DXGI_FORMAT_R16_UINT, true, 0.25f, 2},
      {"D32 -> R32_FLOAT region", DXGI_FORMAT_D32_FLOAT, DXGI_FORMAT_D32_FLOAT, DXGI_FORMAT_R32_FLOAT,
       DXGI_FORMAT_R32_FLOAT, false, 0.75f, 4},
      {"R32 typeless, resource", DXGI_FORMAT_R32_TYPELESS, DXGI_FORMAT_D32_FLOAT, DXGI_FORMAT_R32_TYPELESS,
       DXGI_FORMAT_R32_FLOAT, true, 0.75f, 4},
  };
  const UINT n = sizeof(cases) / sizeof(cases[0]);
  D3D12_HEAP_PROPERTIES rb_heap = {D3D12_HEAP_TYPE_READBACK};
  D3D12_RESOURCE_DESC rb = {};
  rb.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
  rb.Width = 256 * 64 * n; // one 64-row slot per case, rows 256 bytes apart
  rb.Height = rb.DepthOrArraySize = rb.MipLevels = 1;
  rb.SampleDesc.Count = 1;
  rb.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
  ID3D12Resource *readback = nullptr;
  dev->CreateCommittedResource(&rb_heap, D3D12_HEAP_FLAG_NONE, &rb, D3D12_RESOURCE_STATE_COPY_DEST, nullptr,
                               __uuidof(ID3D12Resource), (void **)&readback);
  UINT dsv_step = dev->GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_DSV);
  for (UINT i = 0; i < n; i++) {
    auto &c = cases[i];
    D3D12_CLEAR_VALUE cv = {c.depth_format};
    cv.DepthStencil.Depth = c.clear;
    c.depth = make_texture(c.resource_format, D3D12_RESOURCE_FLAG_ALLOW_DEPTH_STENCIL, D3D12_RESOURCE_STATE_DEPTH_WRITE,
                           &cv);
    c.colour = make_texture(c.colour_resource_format, D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_STATE_COPY_DEST, nullptr);
    if (!c.depth || !c.colour || !readback) {
      printf("FAILED: textures or readback buffer not made\nRESULT: FAIL\n");
      return 1;
    }
    D3D12_CPU_DESCRIPTOR_HANDLE dsv = dsv_heap->GetCPUDescriptorHandleForHeapStart();
    dsv.ptr += i * dsv_step;
    D3D12_DEPTH_STENCIL_VIEW_DESC dd = {c.depth_format, D3D12_DSV_DIMENSION_TEXTURE2D};
    dev->CreateDepthStencilView(c.depth, &dd, dsv);
    list->ClearDepthStencilView(dsv, D3D12_CLEAR_FLAG_DEPTH, c.clear, 0, 0, nullptr);
    barrier(c.depth, D3D12_RESOURCE_STATE_DEPTH_WRITE, D3D12_RESOURCE_STATE_COPY_SOURCE);
    D3D12_TEXTURE_COPY_LOCATION dst = {c.colour, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX};
    D3D12_TEXTURE_COPY_LOCATION src = {c.depth, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX};
    if (c.copy_resource)
      list->CopyResource(c.colour, c.depth);
    else
      list->CopyTextureRegion(&dst, 0, 0, 0, &src, nullptr);
    barrier(c.colour, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_COPY_SOURCE);
    D3D12_TEXTURE_COPY_LOCATION out = {readback, D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT};
    out.PlacedFootprint.Offset = 256 * 64 * i;
    out.PlacedFootprint.Footprint = {c.colour_format, 64, 64, 1, 256};
    D3D12_TEXTURE_COPY_LOCATION in = {c.colour, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX};
    list->CopyTextureRegion(&out, 0, 0, 0, &in, nullptr);
  }
  list->Close();
  queue->ExecuteCommandLists(1, (ID3D12CommandList **)&list);
  wait_idle();

  int failures = 0;
  unsigned char *back = nullptr;
  D3D12_RANGE all = {0, (SIZE_T)rb.Width};
  readback->Map(0, &all, (void **)&back);
  const UINT points[3][2] = {{0, 0}, {32, 32}, {63, 63}};
  for (UINT i = 0; i < n; i++) {
    auto &c = cases[i];
    bool ok = true;
    double got[3];
    for (UINT p = 0; p < 3; p++) {
      const unsigned char *px = back + 256 * 64 * i + points[p][1] * 256 + points[p][0] * c.bytes;
      if (c.bytes == 2) {
        unsigned short v;
        memcpy(&v, px, 2);
        got[p] = v;
        ok = ok && fabs(got[p] - c.clear * 65535.0) <= 1.0; // 16383.75: 16383 or 16384
      } else {
        float v;
        memcpy(&v, px, 4);
        got[p] = v;
        ok = ok && got[p] == c.clear;
      }
    }
    printf("  %-24s %s (read %g %g %g, want %g)\n", c.name, ok ? "ok" : "FAIL", got[0], got[1], got[2],
           c.bytes == 2 ? c.clear * 65535.0 : c.clear);
    failures += ok ? 0 : 1;
  }
  readback->Unmap(0, nullptr);
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
