// Alloy engine test: sampler border colours. Metal has only three (transparent black, opaque black, opaque white);
// Direct3D takes any colour. The engine used opaque white for every other one. Now the nearest is used, red first:
// every format has red, and shadow maps and other one-channel textures read only red. Where red is exactly 0.5,
// alpha decides, then brightness.
// Each case samples a green 4x4 texture far outside its edges (so only the border colour is seen) into a 64x64
// target and reads back the centre:
//   (0, 0, 0, 1) and (1, 1, 1, 1): exact (control)
//   (0.5, 0.5, 0.5, 0): transparent black (FromSoftware's; was opaque white)
//   (0.2, 0.2, 0.2, 1): opaque black (was opaque white)
//   (32, 32, 32, 32):   opaque white (God of War)
//   (1, 1, 1, 0):       opaque white (Far Cry 5; a shadow map reads red, so red must stay 1)
//   (1, 0, 0, 0):       opaque white (the same for a shadow-map border set up with red only)
//   (-3.4e38, 0, 0, 0): transparent black (Fallout; was opaque white)
// On Windows the colour itself is used; Metal can't, so the nearest of its three is checked here.
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o border.exe border.cpp -ld3d11
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstring>
#include <cstdlib>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
static CompileFn compile;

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
  HRESULT hr = compile(src, strlen(src), "border", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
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
  ID3DBlob *vsb = build(vs_source, "vs_5_0"), *psb = build(ps_source, "ps_5_0");
  ID3D11VertexShader *vs = nullptr;
  ID3D11PixelShader *ps = nullptr;
  if (!vsb || !psb || FAILED(dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), nullptr, &vs)) ||
      FAILED(dev->CreatePixelShader(psb->GetBufferPointer(), psb->GetBufferSize(), nullptr, &ps))) {
    printf("FAILED: shaders not made\nRESULT: FAIL\n");
    return 1;
  }
  // A green 4x4 texture: if the border isn't used, the result is green.
  unsigned green[16];
  for (auto &p : green)
    p = 0xff00ff00;
  D3D11_TEXTURE2D_DESC td = {};
  td.Width = td.Height = 4;
  td.MipLevels = td.ArraySize = 1;
  td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  td.SampleDesc.Count = 1;
  td.Usage = D3D11_USAGE_DEFAULT;
  td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  D3D11_SUBRESOURCE_DATA init = {green, 16, 0};
  ID3D11Texture2D *tex = nullptr;
  ID3D11ShaderResourceView *srv = nullptr;
  if (FAILED(dev->CreateTexture2D(&td, &init, &tex)) || FAILED(dev->CreateShaderResourceView(tex, nullptr, &srv))) {
    printf("FAILED: texture\nRESULT: FAIL\n");
    return 1;
  }
  td.Width = td.Height = 64;
  td.BindFlags = D3D11_BIND_RENDER_TARGET;
  ID3D11Texture2D *target = nullptr, *readback = nullptr;
  dev->CreateTexture2D(&td, nullptr, &target);
  td.Usage = D3D11_USAGE_STAGING;
  td.BindFlags = 0;
  td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  dev->CreateTexture2D(&td, nullptr, &readback);
  ID3D11RenderTargetView *rtv = nullptr;
  if (!target || !readback || FAILED(dev->CreateRenderTargetView(target, nullptr, &rtv))) {
    printf("FAILED: target\nRESULT: FAIL\n");
    return 1;
  }
  struct Case {
    const char *name;
    float color[4];
    unsigned char want[4];
  } cases[] = {
      {"(0, 0, 0, 1)", {0, 0, 0, 1}, {0, 0, 0, 255}},
      {"(1, 1, 1, 1)", {1, 1, 1, 1}, {255, 255, 255, 255}},
      {"(0.5, 0.5, 0.5, 0)", {0.5f, 0.5f, 0.5f, 0}, {0, 0, 0, 0}},
      {"(0.2, 0.2, 0.2, 1)", {0.2f, 0.2f, 0.2f, 1}, {0, 0, 0, 255}},
      {"(32, 32, 32, 32)", {32, 32, 32, 32}, {255, 255, 255, 255}},
      {"(1, 1, 1, 0)", {1, 1, 1, 0}, {255, 255, 255, 255}},
      {"(1, 0, 0, 0)", {1, 0, 0, 0}, {255, 255, 255, 255}},
      {"(-3.4e38, 0, 0, 0)", {-3.4e38f, 0, 0, 0}, {0, 0, 0, 0}},
  };
  int failures = 0;
  D3D11_VIEWPORT vp = {0, 0, 64, 64, 0, 1};
  for (auto &c : cases) {
    D3D11_SAMPLER_DESC sd = {};
    sd.Filter = D3D11_FILTER_MIN_MAG_MIP_POINT;
    sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_BORDER;
    sd.ComparisonFunc = D3D11_COMPARISON_NEVER;
    memcpy(sd.BorderColor, c.color, sizeof(sd.BorderColor));
    sd.MaxLOD = D3D11_FLOAT32_MAX;
    ID3D11SamplerState *sampler = nullptr;
    if (FAILED(dev->CreateSamplerState(&sd, &sampler))) {
      printf("  %-20s FAIL (sampler not made)\n", c.name);
      failures++;
      continue;
    }
    const float clear[4] = {0.2f, 0.4f, 0.6f, 0.8f};
    ctx->ClearRenderTargetView(rtv, clear);
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->RSSetViewports(1, &vp);
    ctx->IASetInputLayout(nullptr);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->VSSetShader(vs, nullptr, 0);
    ctx->PSSetShader(ps, nullptr, 0);
    ctx->PSSetShaderResources(0, 1, &srv);
    ctx->PSSetSamplers(0, 1, &sampler);
    ctx->Draw(3, 0);
    ctx->CopyResource(readback, target);
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &m))) {
      printf("  %-20s FAIL (no readback)\n", c.name);
      failures++;
      continue;
    }
    const unsigned char *px = (const unsigned char *)m.pData + 32 * m.RowPitch + 32 * 4;
    bool ok = true;
    for (int i = 0; i < 4; i++)
      ok = ok && abs(px[i] - c.want[i]) <= 1;
    printf("  %-20s %s (pixel %d %d %d %d, want %d %d %d %d)\n", c.name, ok ? "ok" : "FAIL", px[0], px[1], px[2],
           px[3], c.want[0], c.want[1], c.want[2], c.want[3]);
    if (!ok)
      failures++;
    ctx->Unmap(readback, 0);
    sampler->Release();
  }
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
