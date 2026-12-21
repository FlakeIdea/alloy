// Alloy engine test: a pixel shader whose output type doesn't fit its render target (a player's report, Citystate Metropolis:
// Metal "output of type float4 is not compatible with a MTLPixelFormatR8Uint color attachment"). Direct3D 11 draws it
// (the output register's bits are written as the target's type); Metal refused the whole pipeline, so nothing was
// drawn. Each case clears a 64x64 target to 200, draws a full-screen triangle and reads the centre back:
//   float into R8_UNORM (control):  0.5 is written as 128
//   uint into R8_UINT (control):    7 is written as 7
//   float into R8_UINT:             drawn (no longer 200); the value is the float's bits, so it isn't checked
//   uint into R8_UNORM:             drawn (no longer 200 / 255 = 0.784), likewise
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o outtypes.exe outtypes.cpp -ld3d11
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstring>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
static CompileFn compile;

static const char *vs_source = R"(
float4 main(uint id : SV_VertexID) : SV_Position {
  float2 p = float2((id << 1) & 2, id & 2);
  return float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
})";
static const char *ps_float = R"(float4 main() : SV_Target { return float4(0.5, 0.5, 0.5, 1); })";
static const char *ps_uint = R"(uint4 main() : SV_Target { return uint4(7, 7, 7, 7); })";

static ID3DBlob *build(const char *src, const char *profile) {
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(src, strlen(src), "outtypes", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
  if (errors) {
    printf("  compiler: %.*s\n", (int)errors->GetBufferSize(), (const char *)errors->GetBufferPointer());
    errors->Release();
  }
  return SUCCEEDED(hr) ? blob : nullptr;
}

int main() {
  HMODULE dll = LoadLibraryA("d3dcompiler_47.dll");
  compile = dll ? (CompileFn)GetProcAddress(dll, "D3DCompile") : nullptr;
  if (!compile) {
    printf("FAILED: no d3dcompiler_47\nRESULT: FAIL\n");
    return 1;
  }
  ID3D11Device *dev = nullptr;
  ID3D11DeviceContext *ctx = nullptr;
  D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
  if (FAILED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, &level, 1, D3D11_SDK_VERSION, &dev,
                               nullptr, &ctx))) {
    printf("FAILED: D3D11CreateDevice\nRESULT: FAIL\n");
    return 1;
  }
  ID3DBlob *vsb = build(vs_source, "vs_5_0"), *pfb = build(ps_float, "ps_5_0"), *pub = build(ps_uint, "ps_5_0");
  ID3D11VertexShader *vs = nullptr;
  ID3D11PixelShader *psf = nullptr, *psu = nullptr;
  if (!vsb || !pfb || !pub || FAILED(dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), nullptr, &vs)) ||
      FAILED(dev->CreatePixelShader(pfb->GetBufferPointer(), pfb->GetBufferSize(), nullptr, &psf)) ||
      FAILED(dev->CreatePixelShader(pub->GetBufferPointer(), pub->GetBufferSize(), nullptr, &psu))) {
    printf("FAILED: shaders not made\nRESULT: FAIL\n");
    return 1;
  }
  struct Case {
    const char *name;
    DXGI_FORMAT format;
    ID3D11PixelShader *ps;
    int want; // -1: anything but the cleared value
  } cases[] = {
      {"float into R8_UNORM", DXGI_FORMAT_R8_UNORM, psf, 128},
      {"uint into R8_UINT", DXGI_FORMAT_R8_UINT, psu, 7},
      {"float into R8_UINT", DXGI_FORMAT_R8_UINT, psf, -1},
      {"uint into R8_UNORM", DXGI_FORMAT_R8_UNORM, psu, -1},
  };
  int failures = 0;
  D3D11_VIEWPORT vp = {0, 0, 64, 64, 0, 1};
  for (auto &c : cases) {
    D3D11_TEXTURE2D_DESC td = {};
    td.Width = td.Height = 64;
    td.MipLevels = td.ArraySize = 1;
    td.Format = c.format;
    td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DEFAULT;
    td.BindFlags = D3D11_BIND_RENDER_TARGET;
    ID3D11Texture2D *target = nullptr, *readback = nullptr;
    dev->CreateTexture2D(&td, nullptr, &target);
    td.Usage = D3D11_USAGE_STAGING;
    td.BindFlags = 0;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    dev->CreateTexture2D(&td, nullptr, &readback);
    ID3D11RenderTargetView *rtv = nullptr;
    if (!target || !readback || FAILED(dev->CreateRenderTargetView(target, nullptr, &rtv))) {
      printf("  %-22s FAIL (target not made)\n", c.name);
      failures++;
      continue;
    }
    // 200 in both: a UINT target takes the number, a UNORM one 200/255.
    const float clear_uint[4] = {200, 200, 200, 200}, clear_unorm[4] = {200 / 255.f, 0, 0, 0};
    ctx->ClearRenderTargetView(rtv, c.format == DXGI_FORMAT_R8_UINT ? clear_uint : clear_unorm);
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->RSSetViewports(1, &vp);
    ctx->IASetInputLayout(nullptr);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->VSSetShader(vs, nullptr, 0);
    ctx->PSSetShader(c.ps, nullptr, 0);
    ctx->Draw(3, 0);
    ctx->CopyResource(readback, target);
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &m))) {
      printf("  %-22s FAIL (no readback)\n", c.name);
      failures++;
      continue;
    }
    int value = ((const unsigned char *)m.pData)[32 * m.RowPitch + 32];
    bool ok = c.want < 0 ? value != 200 : abs(value - c.want) <= 1;
    printf("  %-22s %s (value %d)%s\n", c.name, ok ? "ok" : "FAIL", value, value == 200 ? " not drawn" : "");
    if (!ok)
      failures++;
    ctx->Unmap(readback, 0);
    ctx->OMSetRenderTargets(0, nullptr, nullptr);
    rtv->Release();
    target->Release();
    readback->Release();
  }
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
