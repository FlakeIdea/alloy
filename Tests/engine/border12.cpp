// Alloy engine test: sampler border colours on DirectX 12 (the DirectX 11 one is border.cpp). Metal has only three
// (transparent black, opaque black, opaque white). Checks both ways a DirectX 12 game gives one:
//   samplers made with CreateSampler, any colour: the nearest of Metal's three is used, red first (every format has
//   red, and shadow maps read only red), then alpha (FromSoftware's (0.5, 0.5, 0.5, 0) was opaque white, Far Cry 5's
//   (1, 1, 1, 0) must stay white);
//   static samplers in a root signature, one of five fixed colours: OPAQUE_BLACK_UINT (3, newer headers) fell to
//   the default and was opaque white. The UINT colours are meant for integer textures; integer textures can't be
//   sampled in shader model 5, so a normal texture is used and the test checks which of Metal's colours was chosen.
// Each case samples a green 4x4 texture far outside its edges (so only the border colour is seen) into a 64x64
// target cleared to (0.2, 0.4, 0.6, 0.8) and reads back the centre.
// Before the fixes (engine 3.0.2): (0.5, 0.5, 0.5, 0), (0.2, 0.2, 0.2, 1), (-3.4e38, 0, 0, 0) and static
// OPAQUE_BLACK_UINT came out white.
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o border12.exe border12.cpp -ldxguid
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
static SerializeFn serialize;
static ID3D12Device *dev;
static ID3D12CommandQueue *queue;
static ID3D12CommandAllocator *allocator;
static ID3D12GraphicsCommandList *list;
static ID3D12Fence *fence;
static UINT64 fence_value;
static HANDLE fence_event;

static const char *vs_source = R"(
float4 main(uint id : SV_VertexID) : SV_Position {
  float2 p = float2((id << 1) & 2, id & 2);
  return float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
})";
static const char *ps_source = R"(
Texture2D t : register(t0);
SamplerState s : register(s0);
float4 main(float4 pos : SV_Position) : SV_Target { return t.SampleLevel(s, float2(2.5, 2.5), 0); })";

static ID3DBlob *build(const char *src, const char *profile) {
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(src, strlen(src), "border12", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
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

static ID3D12Resource *make_buffer(D3D12_HEAP_TYPE type, UINT64 size, D3D12_RESOURCE_STATES state) {
  D3D12_HEAP_PROPERTIES heap = {type};
  D3D12_RESOURCE_DESC d = {};
  d.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
  d.Width = size;
  d.Height = d.DepthOrArraySize = d.MipLevels = 1;
  d.SampleDesc.Count = 1;
  d.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
  ID3D12Resource *r = nullptr;
  dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &d, state, nullptr, __uuidof(ID3D12Resource), (void **)&r);
  return r;
}

static ID3D12Resource *make_texture(UINT size, D3D12_RESOURCE_FLAGS flags, D3D12_RESOURCE_STATES state) {
  D3D12_HEAP_PROPERTIES heap = {D3D12_HEAP_TYPE_DEFAULT};
  D3D12_RESOURCE_DESC d = {};
  d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
  d.Width = d.Height = size;
  d.DepthOrArraySize = d.MipLevels = 1;
  d.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  d.SampleDesc.Count = 1;
  d.Flags = flags;
  ID3D12Resource *r = nullptr;
  dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &d, state, nullptr, __uuidof(ID3D12Resource), (void **)&r);
  return r;
}

// A root signature with the texture (t0) in a table, and s0 either a static sampler (border colour given) or a
// sampler table (static_border < 0).
static ID3D12RootSignature *make_root_signature(int static_border) {
  D3D12_DESCRIPTOR_RANGE srv_range = {D3D12_DESCRIPTOR_RANGE_TYPE_SRV, 1, 0, 0, 0};
  D3D12_DESCRIPTOR_RANGE sampler_range = {D3D12_DESCRIPTOR_RANGE_TYPE_SAMPLER, 1, 0, 0, 0};
  D3D12_ROOT_PARAMETER params[2] = {};
  params[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE;
  params[0].DescriptorTable = {1, &srv_range};
  params[0].ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL;
  params[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE;
  params[1].DescriptorTable = {1, &sampler_range};
  params[1].ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL;
  D3D12_STATIC_SAMPLER_DESC ss = {};
  ss.Filter = D3D12_FILTER_MIN_MAG_MIP_POINT;
  ss.AddressU = ss.AddressV = ss.AddressW = D3D12_TEXTURE_ADDRESS_MODE_BORDER;
  ss.ComparisonFunc = D3D12_COMPARISON_FUNC_NEVER;
  ss.BorderColor = (D3D12_STATIC_BORDER_COLOR)static_border;
  ss.MaxLOD = D3D12_FLOAT32_MAX;
  ss.ShaderVisibility = D3D12_SHADER_VISIBILITY_PIXEL;
  D3D12_ROOT_SIGNATURE_DESC desc = {};
  desc.NumParameters = static_border < 0 ? 2 : 1;
  desc.pParameters = params;
  desc.NumStaticSamplers = static_border < 0 ? 0 : 1;
  desc.pStaticSamplers = &ss;
  ID3DBlob *blob = nullptr, *errors = nullptr;
  ID3D12RootSignature *rs = nullptr;
  if (FAILED(serialize(&desc, D3D_ROOT_SIGNATURE_VERSION_1, &blob, &errors)) ||
      FAILED(dev->CreateRootSignature(0, blob->GetBufferPointer(), blob->GetBufferSize(),
                                      __uuidof(ID3D12RootSignature), (void **)&rs)))
    return nullptr;
  blob->Release();
  return rs;
}

static ID3D12PipelineState *make_pipeline(ID3D12RootSignature *rs, ID3DBlob *vs, ID3DBlob *ps) {
  D3D12_GRAPHICS_PIPELINE_STATE_DESC d = {};
  d.pRootSignature = rs;
  d.VS = {vs->GetBufferPointer(), vs->GetBufferSize()};
  d.PS = {ps->GetBufferPointer(), ps->GetBufferSize()};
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
  dev->CreateGraphicsPipelineState(&d, __uuidof(ID3D12PipelineState), (void **)&pso);
  return pso;
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE dll = LoadLibraryA("d3dcompiler_47.dll");
  compile = dll ? (CompileFn)GetProcAddress(dll, "D3DCompile") : nullptr;
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  auto create = d3d12 ? (CreateDeviceFn)GetProcAddress(d3d12, "D3D12CreateDevice") : nullptr;
  serialize = d3d12 ? (SerializeFn)GetProcAddress(d3d12, "D3D12SerializeRootSignature") : nullptr;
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
  ID3DBlob *vsb = build(vs_source, "vs_5_0"), *psb = build(ps_source, "ps_5_0");
  if (!queue || !allocator || !list || !fence || !vsb || !psb) {
    printf("FAILED: queue, command list or shaders not made\nRESULT: FAIL\n");
    return 1;
  }

  // The green 4x4 texture, filled from an upload buffer (rows 256 bytes apart).
  ID3D12Resource *tex = make_texture(4, D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_STATE_COPY_DEST);
  ID3D12Resource *upload = make_buffer(D3D12_HEAP_TYPE_UPLOAD, 256 * 4, D3D12_RESOURCE_STATE_GENERIC_READ);
  ID3D12Resource *target = make_texture(64, D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET, D3D12_RESOURCE_STATE_RENDER_TARGET);
  ID3D12Resource *readback = make_buffer(D3D12_HEAP_TYPE_READBACK, 256 * 64, D3D12_RESOURCE_STATE_COPY_DEST);
  if (!tex || !upload || !target || !readback) {
    printf("FAILED: resources not made\nRESULT: FAIL\n");
    return 1;
  }
  unsigned char *mapped = nullptr;
  upload->Map(0, nullptr, (void **)&mapped);
  for (int y = 0; y < 4; y++)
    for (int x = 0; x < 4; x++)
      ((unsigned *)(mapped + 256 * y))[x] = 0xff00ff00;
  upload->Unmap(0, nullptr);
  D3D12_TEXTURE_COPY_LOCATION dst = {tex, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX};
  D3D12_TEXTURE_COPY_LOCATION src = {upload, D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT};
  src.PlacedFootprint.Footprint = {DXGI_FORMAT_R8G8B8A8_UNORM, 4, 4, 1, 256};
  list->CopyTextureRegion(&dst, 0, 0, 0, &src, nullptr);
  barrier(tex, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE);
  list->Close();
  queue->ExecuteCommandLists(1, (ID3D12CommandList **)&list);
  wait_idle();

  D3D12_DESCRIPTOR_HEAP_DESC hd = {D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, 1, D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE};
  ID3D12DescriptorHeap *srv_heap = nullptr, *sampler_heap = nullptr, *rtv_heap = nullptr;
  dev->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void **)&srv_heap);
  hd = {D3D12_DESCRIPTOR_HEAP_TYPE_SAMPLER, 8, D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE};
  dev->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void **)&sampler_heap);
  hd = {D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1, D3D12_DESCRIPTOR_HEAP_FLAG_NONE};
  dev->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void **)&rtv_heap);
  if (!srv_heap || !sampler_heap || !rtv_heap) {
    printf("FAILED: descriptor heaps not made\nRESULT: FAIL\n");
    return 1;
  }
  dev->CreateShaderResourceView(tex, nullptr, srv_heap->GetCPUDescriptorHandleForHeapStart());
  D3D12_CPU_DESCRIPTOR_HANDLE rtv = rtv_heap->GetCPUDescriptorHandleForHeapStart();
  dev->CreateRenderTargetView(target, nullptr, rtv);
  UINT sampler_step = dev->GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_SAMPLER);

  struct Case {
    const char *name;
    int static_border; // -1: a sampler made with CreateSampler and this colour
    float color[4];
    unsigned char want[4];
  } cases[] = {
      {"(0, 0, 0, 1)", -1, {0, 0, 0, 1}, {0, 0, 0, 255}},
      {"(1, 1, 1, 1)", -1, {1, 1, 1, 1}, {255, 255, 255, 255}},
      {"(0.5, 0.5, 0.5, 0)", -1, {0.5f, 0.5f, 0.5f, 0}, {0, 0, 0, 0}},
      {"(0.2, 0.2, 0.2, 1)", -1, {0.2f, 0.2f, 0.2f, 1}, {0, 0, 0, 255}},
      {"(32, 32, 32, 32)", -1, {32, 32, 32, 32}, {255, 255, 255, 255}},
      {"(1, 1, 1, 0)", -1, {1, 1, 1, 0}, {255, 255, 255, 255}},
      {"(1, 0, 0, 0)", -1, {1, 0, 0, 0}, {255, 255, 255, 255}},
      {"(-3.4e38, 0, 0, 0)", -1, {-3.4e38f, 0, 0, 0}, {0, 0, 0, 0}},
      {"static TRANSPARENT_BLACK", 0, {}, {0, 0, 0, 0}},
      {"static OPAQUE_BLACK", 1, {}, {0, 0, 0, 255}},
      {"static OPAQUE_WHITE", 2, {}, {255, 255, 255, 255}},
      {"static OPAQUE_BLACK_UINT", 3, {}, {0, 0, 0, 255}},
      {"static OPAQUE_WHITE_UINT", 4, {}, {255, 255, 255, 255}},
  };
  ID3D12RootSignature *table_rs = make_root_signature(-1);
  ID3D12PipelineState *table_pso = table_rs ? make_pipeline(table_rs, vsb, psb) : nullptr;
  int failures = 0, slot = 0;
  for (auto &c : cases) {
    ID3D12RootSignature *rs = c.static_border < 0 ? table_rs : make_root_signature(c.static_border);
    ID3D12PipelineState *pso = c.static_border < 0 ? table_pso : (rs ? make_pipeline(rs, vsb, psb) : nullptr);
    if (!rs || !pso) {
      printf("  %-26s FAIL (%s not made)\n", c.name, rs ? "pipeline" : "root signature");
      failures++;
      continue;
    }
    D3D12_CPU_DESCRIPTOR_HANDLE sampler_cpu = sampler_heap->GetCPUDescriptorHandleForHeapStart();
    D3D12_GPU_DESCRIPTOR_HANDLE sampler_gpu = sampler_heap->GetGPUDescriptorHandleForHeapStart();
    if (c.static_border < 0) {
      sampler_cpu.ptr += slot * sampler_step;
      sampler_gpu.ptr += slot * sampler_step;
      slot++;
      D3D12_SAMPLER_DESC sd = {};
      sd.Filter = D3D12_FILTER_MIN_MAG_MIP_POINT;
      sd.AddressU = sd.AddressV = sd.AddressW = D3D12_TEXTURE_ADDRESS_MODE_BORDER;
      sd.ComparisonFunc = D3D12_COMPARISON_FUNC_NEVER;
      memcpy(sd.BorderColor, c.color, sizeof(sd.BorderColor));
      sd.MaxLOD = D3D12_FLOAT32_MAX;
      dev->CreateSampler(&sd, sampler_cpu);
    }
    allocator->Reset();
    list->Reset(allocator, pso);
    const float clear[4] = {0.2f, 0.4f, 0.6f, 0.8f};
    list->ClearRenderTargetView(rtv, clear, 0, nullptr);
    list->OMSetRenderTargets(1, &rtv, FALSE, nullptr);
    D3D12_VIEWPORT vp = {0, 0, 64, 64, 0, 1};
    D3D12_RECT scissor = {0, 0, 64, 64};
    list->RSSetViewports(1, &vp);
    list->RSSetScissorRects(1, &scissor);
    ID3D12DescriptorHeap *heaps[2] = {srv_heap, sampler_heap};
    list->SetDescriptorHeaps(2, heaps);
    list->SetGraphicsRootSignature(rs);
    list->SetGraphicsRootDescriptorTable(0, srv_heap->GetGPUDescriptorHandleForHeapStart());
    if (c.static_border < 0)
      list->SetGraphicsRootDescriptorTable(1, sampler_gpu);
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
      printf("  %-26s FAIL (no readback)\n", c.name);
      failures++;
      continue;
    }
    const unsigned char *px = data + 32 * 256 + 32 * 4;
    bool ok = true;
    for (int i = 0; i < 4; i++)
      ok = ok && abs(px[i] - c.want[i]) <= 1;
    printf("  %-26s %s (pixel %d %d %d %d, want %d %d %d %d)\n", c.name, ok ? "ok" : "FAIL", px[0], px[1], px[2],
           px[3], c.want[0], c.want[1], c.want[2], c.want[3]);
    if (!ok)
      failures++;
    D3D12_RANGE none = {0, 0};
    readback->Unmap(0, &none);
  }
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
