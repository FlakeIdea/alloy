#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <stdio.h>
// What Direct3D 12 answers for the textures Unreal Engine places with 4 KB alignment. Direct3D allows it when the top
// level's texels fit 64 KB, and then the size must be real: the 3.0.2 engine answered "invalid" for an 80x160 R8G8B8A8
// or B8G8R8A8 texture and Unreal divided by it (Hogwarts Legacy entering Hogsmeade, Automation, Taxi Life:
// EXCEPTION_INT_DIVIDE_BY_ZERO on the render thread). Fails on engine 57b10cb, passes from 6b105b7.
// Only common formats, no 4:2:2 (allocinfo.cpp asks every format).
int main() {
    setvbuf(stdout, nullptr, _IONBF, 0);
    ID3D12Device *dev = nullptr;
    if (FAILED(D3D12CreateDevice(nullptr, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&dev)))) { printf("no device\n"); return 1; }
    static const DXGI_FORMAT fmts[] = { DXGI_FORMAT_B8G8R8A8_TYPELESS, DXGI_FORMAT_R8G8B8A8_UNORM, DXGI_FORMAT_R16G16B16A16_FLOAT,
        DXGI_FORMAT_BC1_UNORM, DXGI_FORMAT_BC3_UNORM, DXGI_FORMAT_BC5_UNORM, DXGI_FORMAT_BC7_UNORM, DXGI_FORMAT_R32_FLOAT, DXGI_FORMAT_R8_UNORM };
    static const UINT sizes[][2] = { {80,160}, {128,128}, {64,64}, {256,64}, {100,100}, {120,120} };
    int bad = 0, asked = 0;
    for (auto f : fmts) for (auto &s : sizes) for (UINT mips = 1; mips <= 3; mips++) {
        D3D12_RESOURCE_DESC d = {}; d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D; d.Alignment = 4096;
        d.Width = s[0]; d.Height = s[1]; d.DepthOrArraySize = 1; d.MipLevels = (UINT16)mips; d.Format = f; d.SampleDesc.Count = 1;
        D3D12_RESOURCE_ALLOCATION_INFO i = dev->GetResourceAllocationInfo(0, 1, &d); asked++;
        // Direct3D allows 4 KB alignment when the top level's texels fit 64 KB; then the answer must be a real size.
        UINT64 bytes = 0;
        switch (f) { case DXGI_FORMAT_BC1_UNORM: bytes = ((s[0]+3)/4)*((s[1]+3)/4)*8ull; break;
                     case DXGI_FORMAT_BC3_UNORM: case DXGI_FORMAT_BC5_UNORM: case DXGI_FORMAT_BC7_UNORM: bytes = ((s[0]+3)/4)*((s[1]+3)/4)*16ull; break;
                     case DXGI_FORMAT_R16G16B16A16_FLOAT: bytes = s[0]*s[1]*8ull; break;
                     case DXGI_FORMAT_R8_UNORM: bytes = s[0]*s[1]*1ull; break;
                     default: bytes = s[0]*s[1]*4ull; }
        bool fits = bytes <= 65536;
        if ((fits && i.SizeInBytes == ~0ull) || !i.SizeInBytes || !i.Alignment) {
            if (bad++ < 10) printf("BAD: format %d %ux%u mips %u -> size %llx align %llu\n", (int)f, s[0], s[1], mips, i.SizeInBytes, i.Alignment);
        }
    }
    printf("asked %d, bad %d\nRESULT: %s\n", asked, bad, bad ? "FAIL" : "PASS");
    return 0;
}
