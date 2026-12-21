// Alloy engine test: pixel shader inputs the vertex shader doesn't provide, on DirectX 12 (psinputs.cpp is the
// DirectX 11 one). A player's report (Devil May Cry 5): "Failed to create PSO: Fragment input(s) user(reg1_0) mismatching
// vertex shader output type(s) or not written by vertex shader". Direct3D draws such a pipeline (an unwritten input
// holds whatever is there, in practice 0; a value written with another type passes on as its bits); Metal refused the
// whole pipeline, so everything drawn with it was missing. Five draws into a cleared 64x64 target, each read back at
// its centre:
//   matched:     the vertex shader writes TEXCOORD0 and the pixel shader reads it (control)
//   missing:     the vertex shader writes only SV_Position; the pixel shader reads TEXCOORD0 too (reads 0)
//   shifted:     the pixel shader reads TEXCOORD0 alone, so its first input is register 0, where the vertex shader
//                has its position (reads 0)
//   other type:  the vertex shader writes TEXCOORD0 as uint (the bits of 0.25, 0.75), the pixel shader reads float:
//                must draw with 64 191, never 0
//   packed:      the pixel shader reads TEXCOORD0 and TEXCOORD1, packed in one register (.xy and .zw); the vertex
//                shader writes only TEXCOORD0. Only TEXCOORD1 may read as 0; TEXCOORD0 keeps 64 191
// Each pixel shader returns (input.xy, 0.5, 1). A draw counts when blue is 0.5 and alpha 1. Before the fix (engine
// 6b105b7 and older) every case but the control was not drawn. Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o psinputs12.exe psinputs12.cpp -ldxguid
#include <windows.h>
#include <d3d12.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstring>
#include <cstdlib>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
typedef HRESULT(WINAPI *CreateDeviceFn)(IUnknown *, D3D_FEATURE_LEVEL, REFIID, void **);
typedef HRESULT(WINAPI *SerializeFn)(const D3D12_ROOT_SIGNATURE_DESC *, D3D_ROOT_SIGNATURE_VERSION, ID3DBlob **,
                                     ID3DBlob **);
static CompileFn compile;
static ID3D12Device *dev;
static ID3D12CommandQueue *queue;
static ID3D12CommandAllocator *allocator;
static ID3D12GraphicsCommandList *list;
static ID3D12Fence *fence;
static UINT64 fence_value;
static HANDLE fence_event;

static const char *vs_position_only = R"(
float4 main(uint id : SV_VertexID) : SV_Position {
  float2 p = float2((id << 1) & 2, id & 2);
  return float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
})";
static const char *vs_with_texcoord = R"(
struct Out { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  float2 p = float2((id << 1) & 2, id & 2);
  o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
  o.tc = float4(0.25, 0.75, 0, 0);
  return o;
})";
static const char *vs_texcoord_as_uint = R"(
struct Out { float4 pos : SV_Position; uint4 tc : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  float2 p = float2((id << 1) & 2, id & 2);
  o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
  o.tc = asuint(float4(0.25, 0.75, 0, 0));
  return o;
})";
static const char *vs_texcoord0_only = R"(
struct Out { float4 pos : SV_Position; float2 a : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  float2 p = float2((id << 1) & 2, id & 2);
  o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
  o.a = float2(0.25, 0.75);
  return o;
})";
static const char *ps_texcoords_packed = R"(
struct In { float4 pos : SV_Position; float2 a : TEXCOORD0; float2 b : TEXCOORD1; };
float4 main(In i) : SV_Target { return float4(i.a, 0.5 + i.b.x + i.b.y, 1); })";
static const char *ps_position_and_texcoord = R"(
struct In { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
float4 main(In i) : SV_Target { return float4(i.tc.xy, 0.5, 1); })";
static const char *ps_texcoord_only = R"(
float4 main(float4 tc : TEXCOORD0) : SV_Target { return float4(tc.xy, 0.5, 1); })";

static ID3DBlob *build(const char *src, const char *profile) {
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(src, strlen(src), "psinputs12", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
  if (errors) {
    printf("  compiler: %.*s\n", (int)errors->GetBufferSize(), (const char *)errors->GetBufferPointer());
    errors->Release();
  }
  return SUCCEEDED(hr) ? blob : nullptr;
}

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

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE dll = LoadLibraryA("d3dcompiler_47.dll");
  compile = dll ? (CompileFn)GetProcAddress(dll, "D3DCompile") : nullptr;
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  auto create = d3d12 ? (CreateDeviceFn)GetProcAddress(d3d12, "D3D12CreateDevice") : nullptr;
  auto serialize = d3d12 ? (SerializeFn)GetProcAddress(d3d12, "D3D12SerializeRootSignature") : nullptr;
  if (!compile || !create || !serialize ||
      FAILED(create(nullptr, D3D_FEATURE_LEVEL_11_0, __uuidof(ID3D12Device), (void **)&dev))) {
    printf("FAILED: no DirectX 12 device or no d3dcompiler_47\nRESULT: FAIL\n");
    return 1;
  }
  D3D12_COMMAND_QUEUE_DESC qd = {D3D12_COMMAND_LIST_TYPE_DIRECT};
  dev->CreateCommandQueue(&qd, __uuidof(ID3D12CommandQueue), (void **)&queue);
  dev->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, __uuidof(ID3D12CommandAllocator), (void **)&allocator);
  dev->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator, nullptr, __uuidof(ID3D12GraphicsCommandList),
                         (void **)&list);
  dev->CreateFence(0, D3D12_FENCE_FLAG_NONE, __uuidof(ID3D12Fence), (void **)&fence);
  fence_event = CreateEventA(nullptr, FALSE, FALSE, nullptr);
  if (!queue || !allocator || !list || !fence) {
    printf("FAILED: queue or command list not made\nRESULT: FAIL\n");
    return 1;
  }
  list->Close();

  D3D12_ROOT_SIGNATURE_DESC rsd = {};
  ID3DBlob *rs_blob = nullptr, *rs_errors = nullptr;
  ID3D12RootSignature *rs = nullptr;
  if (FAILED(serialize(&rsd, D3D_ROOT_SIGNATURE_VERSION_1, &rs_blob, &rs_errors)) ||
      FAILED(dev->CreateRootSignature(0, rs_blob->GetBufferPointer(), rs_blob->GetBufferSize(),
                                      __uuidof(ID3D12RootSignature), (void **)&rs))) {
    printf("FAILED: root signature not made\nRESULT: FAIL\n");
    return 1;
  }

  D3D12_HEAP_PROPERTIES heap = {D3D12_HEAP_TYPE_DEFAULT};
  D3D12_RESOURCE_DESC td = {};
  td.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
  td.Width = td.Height = 64;
  td.DepthOrArraySize = td.MipLevels = 1;
  td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  td.SampleDesc.Count = 1;
  td.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET;
  ID3D12Resource *target = nullptr, *readback = nullptr;
  dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &td, D3D12_RESOURCE_STATE_RENDER_TARGET, nullptr,
                               __uuidof(ID3D12Resource), (void **)&target);
  D3D12_HEAP_PROPERTIES rb_heap = {D3D12_HEAP_TYPE_READBACK};
  D3D12_RESOURCE_DESC bd = {};
  bd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
  bd.Width = 256 * 64;
  bd.Height = bd.DepthOrArraySize = bd.MipLevels = 1;
  bd.SampleDesc.Count = 1;
  bd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
  dev->CreateCommittedResource(&rb_heap, D3D12_HEAP_FLAG_NONE, &bd, D3D12_RESOURCE_STATE_COPY_DEST, nullptr,
                               __uuidof(ID3D12Resource), (void **)&readback);
  D3D12_DESCRIPTOR_HEAP_DESC hd = {D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1, D3D12_DESCRIPTOR_HEAP_FLAG_NONE};
  ID3D12DescriptorHeap *rtv_heap = nullptr;
  dev->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void **)&rtv_heap);
  if (!target || !readback || !rtv_heap) {
    printf("FAILED: resources not made\nRESULT: FAIL\n");
    return 1;
  }
  D3D12_CPU_DESCRIPTOR_HANDLE rtv = rtv_heap->GetCPUDescriptorHandleForHeapStart();
  dev->CreateRenderTargetView(target, nullptr, rtv);

  struct Case {
    const char *name, *vs, *ps;
    int want_r, want_g; // expected red and green, 0-255
  } cases[] = {
      {"matched (control)", vs_with_texcoord, ps_position_and_texcoord, 64, 191},
      {"missing TEXCOORD0", vs_position_only, ps_position_and_texcoord, 0, 0},
      {"shifted to register 0", vs_position_only, ps_texcoord_only, 0, 0},
      {"written as another type", vs_texcoord_as_uint, ps_position_and_texcoord, 64, 191},
      {"packed, one not written", vs_texcoord0_only, ps_texcoords_packed, 64, 191},
  };
  int failures = 0;
  for (auto &c : cases) {
    ID3DBlob *vsb = build(c.vs, "vs_5_0"), *psb = build(c.ps, "ps_5_0");
    if (!vsb || !psb) {
      printf("  %-24s FAIL (shaders not compiled)\n", c.name);
      failures++;
      continue;
    }
    D3D12_GRAPHICS_PIPELINE_STATE_DESC d = {};
    d.pRootSignature = rs;
    d.VS = {vsb->GetBufferPointer(), vsb->GetBufferSize()};
    d.PS = {psb->GetBufferPointer(), psb->GetBufferSize()};
    d.BlendState.RenderTarget[0].RenderTargetWriteMask = D3D12_COLOR_WRITE_ENABLE_ALL;
    d.SampleMask = UINT_MAX;
    d.RasterizerState.FillMode = D3D12_FILL_MODE_SOLID;
    d.RasterizerState.CullMode = D3D12_CULL_MODE_NONE;
    d.RasterizerState.DepthClipEnable = TRUE;
    d.PrimitiveTopologyType = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
    d.NumRenderTargets = 1;
    d.RTVFormats[0] = DXGI_FORMAT_R8G8B8A8_UNORM;
    d.SampleDesc.Count = 1;
    ID3D12PipelineState *pso = nullptr;
    HRESULT hr = dev->CreateGraphicsPipelineState(&d, __uuidof(ID3D12PipelineState), (void **)&pso);
    if (FAILED(hr) || !pso) {
      printf("  %-24s FAIL (pipeline not made: 0x%08lx)\n", c.name, (unsigned long)hr);
      failures++;
      continue;
    }
    allocator->Reset();
    list->Reset(allocator, pso);
    const float clear[4] = {1, 0, 1, 0}; // magenta, alpha 0: nothing drawn
    list->ClearRenderTargetView(rtv, clear, 0, nullptr);
    list->OMSetRenderTargets(1, &rtv, FALSE, nullptr);
    D3D12_VIEWPORT vp = {0, 0, 64, 64, 0, 1};
    D3D12_RECT scissor = {0, 0, 64, 64};
    list->RSSetViewports(1, &vp);
    list->RSSetScissorRects(1, &scissor);
    list->SetGraphicsRootSignature(rs);
    list->IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    list->DrawInstanced(3, 1, 0, 0);
    barrier(target, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_SOURCE);
    D3D12_TEXTURE_COPY_LOCATION from = {target, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX};
    D3D12_TEXTURE_COPY_LOCATION to = {readback, D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT};
    to.PlacedFootprint.Footprint = {DXGI_FORMAT_R8G8B8A8_UNORM, 64, 64, 1, 256};
    list->CopyTextureRegion(&to, 0, 0, 0, &from, nullptr);
    barrier(target, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_RENDER_TARGET);
    list->Close();
    queue->ExecuteCommandLists(1, (ID3D12CommandList **)&list);
    wait_idle();
    unsigned char *data = nullptr;
    D3D12_RANGE range = {0, 256 * 64};
    if (FAILED(readback->Map(0, &range, (void **)&data)) || !data) {
      printf("  %-24s FAIL (no readback)\n", c.name);
      failures++;
      continue;
    }
    const unsigned char *px = data + 32 * 256 + 32 * 4;
    bool drawn = px[2] >= 126 && px[2] <= 130 && px[3] == 255;
    bool values = abs(px[0] - c.want_r) <= 2 && abs(px[1] - c.want_g) <= 2;
    bool ok = drawn && values;
    printf("  %-24s %s (pixel %u %u %u %u)%s\n", c.name, ok ? "ok" : "FAIL", px[0], px[1], px[2], px[3],
           drawn ? (values ? "" : " drawn, wrong values") : " not drawn");
    if (!ok)
      failures++;
    D3D12_RANGE none = {0, 0};
    readback->Unmap(0, &none);
    pso->Release();
    vsb->Release();
    psb->Release();
  }
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
