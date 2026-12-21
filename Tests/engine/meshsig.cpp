// Alloy engine test: command signatures for mesh and ray dispatches (fix 68, a player's report).
// Final Fantasy VII Rebirth makes a DISPATCH_MESH command signature at start ("DispatchIndirectMeshCommandSignature")
// and stopped when the engine refused it (80004001). Mesh shaders and rays stay reported as unsupported; the
// signatures must still be made, and ExecuteIndirect with them must do nothing harmful. No shader runs here.
// Build: x86_64-w64-mingw32-g++ -O1 -static -o meshsig.exe meshsig.cpp
// Prints "RESULT: PASS" or "RESULT: FAIL".
#include <windows.h>
#include <d3d12.h>
#include <cstdio>

typedef HRESULT(WINAPI *CreateDeviceFn)(IUnknown *, D3D_FEATURE_LEVEL, REFIID, void **);
static bool failed;

static ID3D12CommandSignature *make(ID3D12Device *device, D3D12_INDIRECT_ARGUMENT_TYPE type, UINT stride, const char *name) {
  D3D12_INDIRECT_ARGUMENT_DESC argument = {};
  argument.Type = type;
  D3D12_COMMAND_SIGNATURE_DESC desc = {stride, 1, &argument, 0};
  ID3D12CommandSignature *signature = nullptr;
  HRESULT hr = device->CreateCommandSignature(&desc, nullptr, __uuidof(ID3D12CommandSignature), (void **)&signature);
  printf("%s signature (stride %u): 0x%08lx\n", name, stride, (unsigned long)hr);
  if (FAILED(hr) || !signature) {
    printf("FAILED: %s signature refused\n", name);
    failed = true;
  }
  return signature;
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  auto create = d3d12 ? (CreateDeviceFn)GetProcAddress(d3d12, "D3D12CreateDevice") : nullptr;
  ID3D12Device *device = nullptr;
  if (!create || FAILED(create(nullptr, D3D_FEATURE_LEVEL_11_0, __uuidof(ID3D12Device), (void **)&device))) {
    printf("FAILED: no DirectX 12 device\nRESULT: FAIL\n");
    return 1;
  }
  D3D12_FEATURE_DATA_D3D12_OPTIONS7 options7 = {};
  HRESULT hr = device->CheckFeatureSupport(D3D12_FEATURE_D3D12_OPTIONS7, &options7, sizeof(options7));
  printf("mesh shader tier %d (0x%08lx), as reported\n", (int)options7.MeshShaderTier, (unsigned long)hr);

  ID3D12CommandSignature *dispatch = make(device, D3D12_INDIRECT_ARGUMENT_TYPE_DISPATCH, sizeof(D3D12_DISPATCH_ARGUMENTS), "dispatch");
  ID3D12CommandSignature *mesh = make(device, D3D12_INDIRECT_ARGUMENT_TYPE_DISPATCH_MESH, sizeof(D3D12_DISPATCH_MESH_ARGUMENTS), "mesh dispatch");
  ID3D12CommandSignature *rays = make(device, D3D12_INDIRECT_ARGUMENT_TYPE_DISPATCH_RAYS, sizeof(D3D12_DISPATCH_RAYS_DESC), "ray dispatch");

  // ExecuteIndirect with the mesh signature, then wait for the GPU: it must finish.
  if (mesh) {
    D3D12_COMMAND_QUEUE_DESC queue_desc = {D3D12_COMMAND_LIST_TYPE_DIRECT, 0, D3D12_COMMAND_QUEUE_FLAG_NONE, 0};
    ID3D12CommandQueue *queue = nullptr;
    ID3D12CommandAllocator *allocator = nullptr;
    ID3D12GraphicsCommandList *list = nullptr;
    ID3D12Resource *arguments = nullptr;
    ID3D12Fence *fence = nullptr;
    D3D12_HEAP_PROPERTIES upload = {D3D12_HEAP_TYPE_UPLOAD};
    D3D12_RESOURCE_DESC buffer = {};
    buffer.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
    buffer.Width = 256;
    buffer.Height = buffer.DepthOrArraySize = buffer.MipLevels = 1;
    buffer.SampleDesc.Count = 1;
    buffer.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    bool ok = SUCCEEDED(device->CreateCommandQueue(&queue_desc, __uuidof(ID3D12CommandQueue), (void **)&queue)) &&
              SUCCEEDED(device->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, __uuidof(ID3D12CommandAllocator), (void **)&allocator)) &&
              SUCCEEDED(device->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator, nullptr,
                                                  __uuidof(ID3D12GraphicsCommandList), (void **)&list)) &&
              SUCCEEDED(device->CreateCommittedResource(&upload, D3D12_HEAP_FLAG_NONE, &buffer, D3D12_RESOURCE_STATE_GENERIC_READ,
                                                        nullptr, __uuidof(ID3D12Resource), (void **)&arguments)) &&
              SUCCEEDED(device->CreateFence(0, D3D12_FENCE_FLAG_NONE, __uuidof(ID3D12Fence), (void **)&fence));
    if (!ok) {
      printf("FAILED: could not set up a command list\n");
      failed = true;
    } else {
      void *mapped = nullptr;
      D3D12_RANGE none = {0, 0};
      if (SUCCEEDED(arguments->Map(0, &none, &mapped))) {
        memset(mapped, 0, 256);
        ((UINT *)mapped)[0] = 1;  // one group in x, y and z: the engine must still draw nothing
        ((UINT *)mapped)[1] = 1;
        ((UINT *)mapped)[2] = 1;
        arguments->Unmap(0, nullptr);
      }
      list->ExecuteIndirect(mesh, 1, arguments, 0, nullptr, 0);
      if (dispatch)
        list->ExecuteIndirect(dispatch, 0, arguments, 0, nullptr, 0);  // zero commands
      hr = list->Close();
      printf("command list closed: 0x%08lx\n", (unsigned long)hr);
      if (FAILED(hr))
        failed = true;
      ID3D12CommandList *lists[] = {list};
      queue->ExecuteCommandLists(1, lists);
      queue->Signal(fence, 1);
      HANDLE done = CreateEventA(nullptr, FALSE, FALSE, nullptr);
      fence->SetEventOnCompletion(1, done);
      DWORD wait = WaitForSingleObject(done, 10000);
      printf("GPU finished the list: %s (fence %llu)\n", wait == WAIT_OBJECT_0 ? "yes" : "NO",
             (unsigned long long)fence->GetCompletedValue());
      if (wait != WAIT_OBJECT_0)
        failed = true;
      CloseHandle(done);
    }
    if (fence) fence->Release();
    if (arguments) arguments->Release();
    if (list) list->Release();
    if (allocator) allocator->Release();
    if (queue) queue->Release();
  }
  if (rays) rays->Release();
  if (mesh) mesh->Release();
  if (dispatch) dispatch->Release();
  device->Release();
  printf("RESULT: %s\n", failed ? "FAIL" : "PASS");
  return failed ? 1 : 0;
}
