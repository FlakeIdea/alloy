// Alloy engine test: uploading the smallest mips of a block-compressed DirectX 12 texture. A BC1 texture's 2x2 and
// 1x1 mips still hold a whole 4x4 block, and their footprints in a buffer are 4x4 (as Windows' GetCopyableFootprints
// gives them). Metal wants a copy to stop at the texture's edge: its validation layer refused 1712 such copies at
// Cyberpunk 2077's title, "(destinationOrigin.x + sourceSize.width)(4) must be <= width(2)".
// Fills every mip of an 8x8 BC1 texture (8, 4, 2 and 1 texels wide) from an upload buffer, one copy per mip with a
// 4x4-aligned footprint, copies them all back into a readback buffer and compares the blocks. Run it under Metal's
// validation layer as well: there must be no "Copy From Buffer Validation" (engine 3.0.2 gives two, mips 2 and 3).
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o bccopy12.exe bccopy12.cpp -ldxguid
#include <windows.h>
#include <d3d12.h>
#include <cstdio>
#include <cstring>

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
  if (!queue || !allocator || !list || !fence) {
    printf("FAILED: queue or command list not made\nRESULT: FAIL\n");
    return 1;
  }

  const UINT mips = 4, size = 8, block_bytes = 8; // BC1: 8 bytes per 4x4 block
  D3D12_RESOURCE_DESC td = {};
  td.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
  td.Width = td.Height = size;
  td.DepthOrArraySize = 1;
  td.MipLevels = mips;
  td.Format = DXGI_FORMAT_BC1_UNORM;
  td.SampleDesc.Count = 1;
  td.Layout = D3D12_TEXTURE_LAYOUT_UNKNOWN;
  D3D12_HEAP_PROPERTIES heap = {D3D12_HEAP_TYPE_DEFAULT};
  ID3D12Resource *tex = nullptr;
  dev->CreateCommittedResource(&heap, D3D12_HEAP_FLAG_NONE, &td, D3D12_RESOURCE_STATE_COPY_DEST, nullptr,
                               __uuidof(ID3D12Resource), (void **)&tex);
  // One 512-byte slot per mip (the placement alignment), rows 256 bytes apart (the pitch alignment).
  ID3D12Resource *upload = make_buffer(D3D12_HEAP_TYPE_UPLOAD, 512 * mips, D3D12_RESOURCE_STATE_GENERIC_READ);
  ID3D12Resource *readback = make_buffer(D3D12_HEAP_TYPE_READBACK, 512 * mips, D3D12_RESOURCE_STATE_COPY_DEST);
  if (!tex || !upload || !readback) {
    printf("FAILED: texture or buffers not made\nRESULT: FAIL\n");
    return 1;
  }

  D3D12_PLACED_SUBRESOURCE_FOOTPRINT fp[mips];
  UINT blocks_x[mips], blocks_y[mips];
  unsigned char *up = nullptr;
  upload->Map(0, nullptr, (void **)&up);
  for (UINT m = 0; m < mips; m++) {
    UINT w = size >> m ? size >> m : 1;
    blocks_x[m] = blocks_y[m] = (w + 3) / 4;
    fp[m].Offset = 512 * m;
    fp[m].Footprint = {DXGI_FORMAT_BC1_UNORM, blocks_x[m] * 4, blocks_y[m] * 4, 1, 256};
    for (UINT by = 0; by < blocks_y[m]; by++)
      for (UINT b = 0; b < blocks_x[m] * block_bytes; b++)
        up[fp[m].Offset + by * 256 + b] = (unsigned char)(m * 64 + by * 32 + b + 1);
  }
  upload->Unmap(0, nullptr);

  for (UINT m = 0; m < mips; m++) {
    D3D12_TEXTURE_COPY_LOCATION dst = {tex, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX}, src = {upload};
    dst.SubresourceIndex = m;
    src.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
    src.PlacedFootprint = fp[m];
    list->CopyTextureRegion(&dst, 0, 0, 0, &src, nullptr);
  }
  D3D12_RESOURCE_BARRIER rb = {};
  rb.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
  rb.Transition.pResource = tex;
  rb.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
  rb.Transition.StateBefore = D3D12_RESOURCE_STATE_COPY_DEST;
  rb.Transition.StateAfter = D3D12_RESOURCE_STATE_COPY_SOURCE;
  list->ResourceBarrier(1, &rb);
  for (UINT m = 0; m < mips; m++) {
    D3D12_TEXTURE_COPY_LOCATION dst = {readback}, src = {tex, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX};
    src.SubresourceIndex = m;
    dst.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
    dst.PlacedFootprint = fp[m];
    list->CopyTextureRegion(&dst, 0, 0, 0, &src, nullptr);
  }
  list->Close();
  queue->ExecuteCommandLists(1, (ID3D12CommandList **)&list);
  wait_idle();

  int failures = 0;
  unsigned char *back = nullptr;
  D3D12_RANGE all = {0, 512 * mips};
  readback->Map(0, &all, (void **)&back);
  for (UINT m = 0; m < mips; m++) {
    UINT w = size >> m ? size >> m : 1, bad = 0;
    for (UINT by = 0; by < blocks_y[m]; by++)
      for (UINT b = 0; b < blocks_x[m] * block_bytes; b++)
        if (back[fp[m].Offset + by * 256 + b] != (unsigned char)(m * 64 + by * 32 + b + 1))
          bad++;
    printf("  mip %u (%ux%u, footprint %ux%u)  %s", m, w, w, fp[m].Footprint.Width, fp[m].Footprint.Height,
           bad ? "FAIL" : "ok");
    if (bad)
      printf(" (%u of %u bytes differ; first %02x %02x %02x %02x)", bad, blocks_x[m] * blocks_y[m] * block_bytes,
             back[fp[m].Offset], back[fp[m].Offset + 1], back[fp[m].Offset + 2], back[fp[m].Offset + 3]);
    printf("\n");
    failures += bad ? 1 : 0;
  }
  readback->Unmap(0, nullptr);
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
