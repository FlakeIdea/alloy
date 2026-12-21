// What Direct3D 12 says a texture needs (GetResourceAllocationInfo) must never be 0 bytes or have 0 alignment for a
// texture it accepts: Unreal Engine's allocator divides by the answer (reports from Automation and Taxi Life,
// "EXCEPTION_INT_DIVIDE_BY_ZERO" in FD3D12SegListAllocator::Allocate while an 80x160 B8G8R8A8_TYPELESS texture is made).
// Asks for every format, at the sizes and alignments Unreal uses for small textures.
#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <stdio.h>

int main()
{
    setvbuf(stdout, nullptr, _IONBF, 0);
    ID3D12Device *dev = nullptr;
    if (FAILED(D3D12CreateDevice(nullptr, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&dev)))) { printf("no device\nRESULT: FAIL\n"); return 1; }
    static const UINT sizes[][2] = { {80, 160}, {1, 1}, {4, 4}, {256, 256}, {1920, 1080} };
    static const UINT64 aligns[] = { 0, 4096, 65536 };
    static const D3D12_RESOURCE_FLAGS flags[] = { D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET };
    int asked = 0, zero = 0, refused = 0;
    for (UINT format = 1; format <= 115; format++) {
        for (auto &size : sizes) for (UINT64 align : aligns) for (auto flag : flags) for (UINT mips = 1; mips <= 2; mips++) {
            D3D12_RESOURCE_DESC d = {};
            d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
            d.Alignment = align; d.Width = size[0]; d.Height = size[1]; d.DepthOrArraySize = 1;
            d.MipLevels = (UINT16)mips; d.Format = (DXGI_FORMAT)format; d.SampleDesc.Count = 1; d.Flags = flag;
            D3D12_RESOURCE_ALLOCATION_INFO info = dev->GetResourceAllocationInfo(0, 1, &d);
            asked++;
            if (info.SizeInBytes == ~0ull) { refused++; continue; }
            if (!info.SizeInBytes || !info.Alignment) {
                if (zero++ < 12) printf("ZERO: format %u %ux%u align %llu flags %u mips %u -> size %llu align %llu\n",
                                        format, size[0], size[1], align, (UINT)flag, mips, info.SizeInBytes, info.Alignment);
            }
        }
    }
    D3D12_RESOURCE_DESC d = {};
    d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D; d.Alignment = 4096; d.Width = 80; d.Height = 160; d.DepthOrArraySize = 1;
    d.MipLevels = 1; d.Format = DXGI_FORMAT_B8G8R8A8_TYPELESS; d.SampleDesc.Count = 1;
    D3D12_RESOURCE_ALLOCATION_INFO info = dev->GetResourceAllocationInfo(0, 1, &d);
    printf("80x160 B8G8R8A8_TYPELESS at 4096: size %llu align %llu\n", info.SizeInBytes, info.Alignment);
    // The small-texture alignment (4096) is allowed for a texture whose largest level fits in 64 KB and that is no
    // render target or depth buffer; Unreal asks with it first for every small texture. The usual formats must be
    // answered at every alignment.
    static const DXGI_FORMAT usual[] = { DXGI_FORMAT_B8G8R8A8_TYPELESS, DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_FORMAT_R8G8B8A8_TYPELESS,
                                         DXGI_FORMAT_R8G8B8A8_UNORM, DXGI_FORMAT_R8_UNORM, DXGI_FORMAT_BC1_UNORM, DXGI_FORMAT_BC7_UNORM };
    int refusedUsual = 0;
    for (DXGI_FORMAT f : usual) for (UINT64 align : aligns) {
        d.Format = f; d.Alignment = align;
        info = dev->GetResourceAllocationInfo(0, 1, &d);
        if (info.SizeInBytes == ~0ull || !info.SizeInBytes) { refusedUsual++; printf("REFUSED: format %u 80x160 align %llu\n", (UINT)f, align); }
    }
    if (refusedUsual) zero += refusedUsual;
    // And such a texture can be made where its answer says: several of them one after another in a heap, at 4 KB steps.
    d.Format = DXGI_FORMAT_B8G8R8A8_TYPELESS; d.Alignment = 4096;
    info = dev->GetResourceAllocationInfo(0, 1, &d);
    D3D12_HEAP_DESC hd = {}; hd.SizeInBytes = 4 << 20; hd.Properties.Type = D3D12_HEAP_TYPE_DEFAULT;
    hd.Flags = D3D12_HEAP_FLAG_DENY_BUFFERS | D3D12_HEAP_FLAG_DENY_RT_DS_TEXTURES;
    ID3D12Heap *heap = nullptr; HRESULT hr = dev->CreateHeap(&hd, IID_PPV_ARGS(&heap));
    printf("heap %08lx\n", hr);
    if (SUCCEEDED(hr) && info.SizeInBytes != ~0ull) {
        UINT64 offset = 4096; int made = 0;
        ID3D12Resource *keep[4] = {};
        for (int i = 0; i < 4; i++) {
            hr = dev->CreatePlacedResource(heap, offset, &d, D3D12_RESOURCE_STATE_COPY_DEST, nullptr, IID_PPV_ARGS(&keep[i]));
            printf("placed at %llu: %08lx\n", offset, hr);
            if (SUCCEEDED(hr)) made++;
            offset += (info.SizeInBytes + 4095) & ~4095ull;
        }
        if (made != 4) zero++;
    } else zero++;
    printf("asked %d, refused %d, zero %d\n", asked, refused, zero);
    printf(zero ? "RESULT: FAIL\n" : "RESULT: PASS\n");
    return zero ? 1 : 0;
}
