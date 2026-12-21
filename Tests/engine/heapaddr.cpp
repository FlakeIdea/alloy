// Alloy engine test: ID3D12Device3::OpenExistingHeapFromAddress (DXMT de55240, a player's report).
// A heap over this program's own memory: a buffer placed in it must give the GPU what the CPU wrote there, and what
// the GPU writes into it must show up in that memory. Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o heapaddr.exe heapaddr.cpp
//
// Run it in an environment that uses Alloy's DirectX 12 engine (for example with alloyctl run ... --graphics dxmt).
#include <windows.h>
#include <d3d12.h>
#include <cstdio>
#include <cstring>

#define CHECK(hr, what)                                                                                                \
  do {                                                                                                                 \
    HRESULT h_ = (hr);                                                                                                 \
    if (FAILED(h_)) {                                                                                                  \
      printf("FAILED %s: 0x%08lx\nRESULT: FAIL\n", what, (unsigned long)h_);                                           \
      return 1;                                                                                                        \
    }                                                                                                                  \
  } while (0)

typedef HRESULT(WINAPI *CreateDeviceFn)(IUnknown *, D3D_FEATURE_LEVEL, REFIID, void **);

static unsigned char pattern(size_t i) { return (unsigned char)(i * 7 + 3); }
static unsigned char upload_pattern(size_t i) { return (unsigned char)(255 - i % 251); }

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  if (!d3d12) {
    printf("FAILED: no d3d12.dll\nRESULT: FAIL\n");
    return 1;
  }
  auto create = (CreateDeviceFn)GetProcAddress(d3d12, "D3D12CreateDevice");
  ID3D12Device *device = nullptr;
  CHECK(create(nullptr, D3D_FEATURE_LEVEL_11_0, __uuidof(ID3D12Device), (void **)&device), "D3D12CreateDevice");
  ID3D12Device3 *device3 = nullptr;
  CHECK(device->QueryInterface(__uuidof(ID3D12Device3), (void **)&device3), "QueryInterface(ID3D12Device3)");

  const SIZE_T size = 1 << 20;
  unsigned char *memory = (unsigned char *)VirtualAlloc(nullptr, size, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
  if (!memory) {
    printf("FAILED: VirtualAlloc\nRESULT: FAIL\n");
    return 1;
  }
  for (SIZE_T i = 0; i < size; i++)
    memory[i] = pattern(i);

  // An address inside an allocation is refused, as on Windows.
  ID3D12Heap *inside = nullptr;
  HRESULT hr = device3->OpenExistingHeapFromAddress(memory + 4096, __uuidof(ID3D12Heap), (void **)&inside);
  printf("address inside an allocation: 0x%08lx (%s)\n", (unsigned long)hr, FAILED(hr) ? "refused, ok" : "accepted, WRONG");
  int wrong = SUCCEEDED(hr);

  ID3D12Heap *heap = nullptr;
  CHECK(device3->OpenExistingHeapFromAddress(memory, __uuidof(ID3D12Heap), (void **)&heap), "OpenExistingHeapFromAddress");
  D3D12_HEAP_DESC hd = heap->GetDesc();
  printf("heap: %llu bytes, type %d, cpu page %d, pool %d, flags 0x%x\n", (unsigned long long)hd.SizeInBytes,
         (int)hd.Properties.Type, (int)hd.Properties.CPUPageProperty, (int)hd.Properties.MemoryPoolPreference,
         (unsigned)hd.Flags);
  if (hd.SizeInBytes != size)
    wrong = 1;

  // Two placed buffers: the GPU reads one (at 64 KB) and writes the other (at 256 KB).
  D3D12_RESOURCE_DESC rd = {};
  rd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
  rd.Width = 65536;
  rd.Height = 1;
  rd.DepthOrArraySize = 1;
  rd.MipLevels = 1;
  rd.SampleDesc.Count = 1;
  rd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
  ID3D12Resource *src = nullptr, *dst = nullptr;
  CHECK(device->CreatePlacedResource(heap, 65536, &rd, D3D12_RESOURCE_STATE_COMMON, nullptr, __uuidof(ID3D12Resource),
                                     (void **)&src),
        "CreatePlacedResource (read)");
  CHECK(device->CreatePlacedResource(heap, 262144, &rd, D3D12_RESOURCE_STATE_COMMON, nullptr, __uuidof(ID3D12Resource),
                                     (void **)&dst),
        "CreatePlacedResource (write)");

  // Buffers only: a texture is refused.
  D3D12_RESOURCE_DESC td = {};
  td.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
  td.Width = 64;
  td.Height = 64;
  td.DepthOrArraySize = 1;
  td.MipLevels = 1;
  td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  td.SampleDesc.Count = 1;
  ID3D12Resource *tex = nullptr;
  hr = device->CreatePlacedResource(heap, 524288, &td, D3D12_RESOURCE_STATE_COMMON, nullptr, __uuidof(ID3D12Resource),
                                    (void **)&tex);
  printf("texture in it: 0x%08lx (%s)\n", (unsigned long)hr, FAILED(hr) ? "refused, ok" : "accepted");

  D3D12_HEAP_PROPERTIES rb = {}, up = {};
  rb.Type = D3D12_HEAP_TYPE_READBACK;
  up.Type = D3D12_HEAP_TYPE_UPLOAD;
  ID3D12Resource *readback = nullptr, *upload = nullptr;
  CHECK(device->CreateCommittedResource(&rb, D3D12_HEAP_FLAG_NONE, &rd, D3D12_RESOURCE_STATE_COPY_DEST, nullptr,
                                        __uuidof(ID3D12Resource), (void **)&readback),
        "readback buffer");
  CHECK(device->CreateCommittedResource(&up, D3D12_HEAP_FLAG_NONE, &rd, D3D12_RESOURCE_STATE_GENERIC_READ, nullptr,
                                        __uuidof(ID3D12Resource), (void **)&upload),
        "upload buffer");
  unsigned char *u = nullptr;
  D3D12_RANGE none = {0, 0};
  CHECK(upload->Map(0, &none, (void **)&u), "Map upload");
  for (int i = 0; i < 65536; i++)
    u[i] = upload_pattern(i);
  upload->Unmap(0, nullptr);

  // The CPU changes the memory again just before the GPU copies it: the GPU must see this too.
  memory[65536] = 0x5A;
  memory[65536 + 65535] = 0xA5;

  ID3D12CommandQueue *queue;
  ID3D12CommandAllocator *alloc;
  ID3D12GraphicsCommandList *list;
  ID3D12Fence *fence;
  D3D12_COMMAND_QUEUE_DESC qd = {};
  qd.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
  CHECK(device->CreateCommandQueue(&qd, __uuidof(ID3D12CommandQueue), (void **)&queue), "CreateCommandQueue");
  CHECK(device->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, __uuidof(ID3D12CommandAllocator), (void **)&alloc),
        "CreateCommandAllocator");
  CHECK(device->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, nullptr, __uuidof(ID3D12GraphicsCommandList),
                                  (void **)&list),
        "CreateCommandList");
  list->CopyBufferRegion(readback, 0, src, 0, 65536);
  list->CopyBufferRegion(dst, 0, upload, 0, 65536);
  CHECK(list->Close(), "Close");
  queue->ExecuteCommandLists(1, (ID3D12CommandList **)&list);
  CHECK(device->CreateFence(0, D3D12_FENCE_FLAG_NONE, __uuidof(ID3D12Fence), (void **)&fence), "CreateFence");
  HANDLE ev = CreateEventA(nullptr, FALSE, FALSE, nullptr);
  queue->Signal(fence, 1);
  fence->SetEventOnCompletion(1, ev);
  if (WaitForSingleObject(ev, 10000) != WAIT_OBJECT_0) {
    printf("FAILED: the GPU didn't finish in 10 s\nRESULT: FAIL\n");
    return 1;
  }

  unsigned char *r = nullptr;
  D3D12_RANGE all = {0, 65536};
  CHECK(readback->Map(0, &all, (void **)&r), "Map readback");
  int bad_read = 0, bad_write = 0;
  for (int i = 0; i < 65536; i++)
    if (r[i] != memory[65536 + i])
      bad_read++;
  for (int i = 0; i < 65536; i++)
    if (memory[262144 + i] != upload_pattern(i))
      bad_write++;
  printf("GPU read of the program's memory: %s (%d bytes differ; first 0x%02x, last 0x%02x)\n", bad_read ? "WRONG" : "ok",
         bad_read, r[0], r[65535]);
  printf("GPU write into the program's memory: %s (%d bytes differ)\n", bad_write ? "WRONG" : "ok", bad_write);

  void *m = nullptr;
  hr = dst->Map(0, &none, &m);
  printf("Map of a placed buffer: 0x%08lx, %s\n", (unsigned long)hr,
         m == memory + 262144 ? "the program's own memory, ok" : "another address, WRONG");
  if (m != memory + 262144)
    wrong = 1;

  int failed = bad_read || bad_write || wrong;
  printf(failed ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failed;
}
