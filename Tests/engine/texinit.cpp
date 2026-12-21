// A texture's starting data (D3D11_SUBRESOURCE_DATA) must arrive whole, whatever pitch the game passes where the pitch
// has no meaning: SysMemPitch for a texture one row high (D3D11 only uses it to find the next row; games often pass
// 0, as Age of Empires II DE does for its 256x1 UI gradient ramps), SysMemSlicePitch for a 3D texture one slice deep.
// Also checks ordinary tight and padded pitches. Each texture is read back through a staging copy.
//
// Build: x86_64-w64-mingw32-g++ -O1 -static texinit.cpp -o texinit.exe -ld3d11
// Prints "RESULT: PASS" when every texture reads back exactly as it was given.
#include <d3d11.h>
#include <stdio.h>
#include <string.h>
#include <vector>

static ID3D11Device *device;
static ID3D11DeviceContext *context;

struct Case {
    const char *name;
    D3D11_USAGE usage;
    bool is3d;
    UINT width, height, depth, pitch, slicePitch; // pitch and slicePitch as the game passes them
};

static bool run(const Case &c)
{
    const UINT texel = 4, row = c.width * texel;
    // The game's data, laid out with the game's pitches (a pitch smaller than a row means "tightly packed").
    UINT stride = c.pitch >= row ? c.pitch : row;
    UINT image = c.slicePitch >= stride * c.height ? c.slicePitch : stride * c.height;
    std::vector<unsigned char> data(image * c.depth + 64, 0xEE);
    for (UINT z = 0; z < c.depth; z++)
        for (UINT y = 0; y < c.height; y++)
            for (UINT x = 0; x < row; x++)
                data[z * image + y * stride + x] = (unsigned char)(x * 7 + y * 31 + z * 101 + 1);
    D3D11_SUBRESOURCE_DATA init = {data.data(), c.pitch, c.slicePitch};

    ID3D11Resource *tex = nullptr, *readback = nullptr;
    HRESULT hr;
    UINT cpu = c.usage == D3D11_USAGE_DYNAMIC ? D3D11_CPU_ACCESS_WRITE
             : c.usage == D3D11_USAGE_STAGING ? D3D11_CPU_ACCESS_READ : 0;
    UINT bind = c.usage == D3D11_USAGE_STAGING ? 0 : D3D11_BIND_SHADER_RESOURCE;
    if (c.is3d) {
        D3D11_TEXTURE3D_DESC d = {c.width, c.height, c.depth, 1, DXGI_FORMAT_R8G8B8A8_UNORM, c.usage, bind, cpu, 0};
        hr = device->CreateTexture3D(&d, &init, (ID3D11Texture3D **)&tex);
        d.Usage = D3D11_USAGE_STAGING; d.BindFlags = 0; d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        if (SUCCEEDED(hr)) hr = device->CreateTexture3D(&d, nullptr, (ID3D11Texture3D **)&readback);
    } else {
        D3D11_TEXTURE2D_DESC d = {c.width, c.height, 1, 1, DXGI_FORMAT_R8G8B8A8_UNORM, {1, 0}, c.usage, bind, cpu, 0};
        hr = device->CreateTexture2D(&d, &init, (ID3D11Texture2D **)&tex);
        d.Usage = D3D11_USAGE_STAGING; d.BindFlags = 0; d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        if (SUCCEEDED(hr) && c.usage != D3D11_USAGE_STAGING)
            hr = device->CreateTexture2D(&d, nullptr, (ID3D11Texture2D **)&readback);
    }
    if (FAILED(hr)) { printf("  %-46s create failed %08lx\n", c.name, (unsigned long)hr); return false; }
    ID3D11Resource *source = tex;
    if (readback) { context->CopyResource(readback, tex); source = readback; }

    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(hr = context->Map(source, 0, D3D11_MAP_READ, 0, &m))) {
        printf("  %-46s map failed %08lx\n", c.name, (unsigned long)hr);
        return false;
    }
    UINT wrong = 0;
    for (UINT z = 0; z < c.depth; z++)
        for (UINT y = 0; y < c.height; y++)
            for (UINT x = 0; x < row; x++)
                if (((unsigned char *)m.pData)[z * m.DepthPitch + y * m.RowPitch + x] != data[z * image + y * stride + x]) wrong++;
    context->Unmap(source, 0);
    printf("  %-46s %s (%u of %u bytes wrong)\n", c.name, wrong ? "FAIL" : "ok", wrong, row * c.height * c.depth);
    if (readback) readback->Release();
    tex->Release();
    return !wrong;
}

int main()
{
    setvbuf(stdout, NULL, _IONBF, 0);
    D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
    if (FAILED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, &level, 1, D3D11_SDK_VERSION, &device,
                                 nullptr, &context))) {
        printf("no D3D11 device\nRESULT: FAIL\n");
        return 1;
    }
    const Case cases[] = {
        {"default 256x1, pitch 0", D3D11_USAGE_DEFAULT, false, 256, 1, 1, 0, 0},
        {"immutable 256x1, pitch 0", D3D11_USAGE_IMMUTABLE, false, 256, 1, 1, 0, 0},
        {"staging 256x1, pitch 0", D3D11_USAGE_STAGING, false, 256, 1, 1, 0, 0},
        {"dynamic 256x1, pitch 0", D3D11_USAGE_DYNAMIC, false, 256, 1, 1, 0, 0},
        {"default 256x1, pitch 4 (smaller than a row)", D3D11_USAGE_DEFAULT, false, 256, 1, 1, 4, 0},
        {"default 3D 16x16x1, slice pitch 0", D3D11_USAGE_DEFAULT, true, 16, 16, 1, 64, 0},
        {"default 3D 16x16x1, pitch 0, slice pitch 0", D3D11_USAGE_DEFAULT, true, 16, 1, 1, 0, 0},
        {"default 64x4, tight pitch", D3D11_USAGE_DEFAULT, false, 64, 4, 1, 256, 0},
        {"default 64x4, padded pitch", D3D11_USAGE_DEFAULT, false, 64, 4, 1, 320, 0},
        {"staging 64x4, padded pitch", D3D11_USAGE_STAGING, false, 64, 4, 1, 320, 0},
        {"dynamic 64x4, padded pitch", D3D11_USAGE_DYNAMIC, false, 64, 4, 1, 320, 0},
        {"default 3D 16x16x2, padded pitches", D3D11_USAGE_DEFAULT, true, 16, 16, 2, 80, 1536},
    };
    int failed = 0;
    for (const Case &c : cases) failed += !run(c);
    printf("RESULT: %s\n", failed ? "FAIL" : "PASS");
    return failed ? 1 : 0;
}
