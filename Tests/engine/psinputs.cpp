// Alloy engine test: shader inputs nobody provides. A pixel shader that reads an input its vertex shader doesn't
// write (a player's report, Arctic Drive: Metal "Fragment input(s) `user(reg6_0)` mismatching vertex shader output type(s) or
// not written by vertex shader"), and a vertex shader with an input while no input layout is bound (Risk of Rain 2:
// "Vertex function has input attributes but no vertex descriptor was set"). Direct3D 11 draws both (the inputs hold
// whatever is there, in practice 0); Metal refused the whole pipeline, so nothing was drawn. Six draws into a cleared
// 64x64 target, each read back at its centre:
//   matched:   the vertex shader writes TEXCOORD0 and the pixel shader reads it (control)
//   missing:   the vertex shader writes only SV_Position; the pixel shader reads TEXCOORD0 too
//   shifted:   the pixel shader reads TEXCOORD0 alone, so its first input is register 0, where the vertex shader has
//              its position (the other report, a pixel shader reading user(reg0_0))
//   no layout: the vertex shader reads COLOR0 and passes it on as TEXCOORD0, with no input layout bound
//   other type: the vertex shader writes TEXCOORD0 as uint (the bits of 0.25, 0.75), the pixel shader reads float.
//              Metal refuses it with the same message as an unwritten input, but this value is written, so it must
//              not become 0: Windows passes the bits on (64 191), and so does the engine since DXMT 0023 (with
//              winemetal.so's converter option 15); before, it was not drawn
//   packed:    the pixel shader reads TEXCOORD0 and TEXCOORD1, packed in one register (.xy and .zw); the vertex
//              shader writes only TEXCOORD0. Only TEXCOORD1 may read as 0 (it adds to blue); TEXCOORD0 keeps 64 191
// Each pixel shader returns (input.xy, 0.5, 1). A draw counts when blue is 0.5 and alpha 1; the unwritten inputs
// must read as 0. Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o psinputs.exe psinputs.cpp -ld3d11
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstring>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
static CompileFn compile;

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
static const char *vs_input_no_layout = R"(
struct Out { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
Out main(uint id : SV_VertexID, float4 color : COLOR0) {
  Out o;
  float2 p = float2((id << 1) & 2, id & 2);
  o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
  o.tc = color;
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
  HRESULT hr = compile(src, strlen(src), "psinputs", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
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
  D3D11_TEXTURE2D_DESC td = {};
  td.Width = td.Height = 64;
  td.MipLevels = td.ArraySize = 1;
  td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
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
  dev->CreateRenderTargetView(target, nullptr, &rtv);
  D3D11_VIEWPORT vp = {0, 0, 64, 64, 0, 1};

  struct Case {
    const char *name, *vs, *ps;
    int want_r, want_g; // expected red and green, 0-255
    bool not_drawn_ok;  // written with another type: not drawn is accepted, 0 is not
  } cases[] = {
      {"matched (control)", vs_with_texcoord, ps_position_and_texcoord, 64, 191},
      {"missing TEXCOORD0", vs_position_only, ps_position_and_texcoord, 0, 0},
      {"shifted to register 0", vs_position_only, ps_texcoord_only, 0, 0},
      {"input, no input layout", vs_input_no_layout, ps_position_and_texcoord, 0, 0},
      {"written as another type", vs_texcoord_as_uint, ps_position_and_texcoord, 64, 191},
      {"packed, one not written", vs_texcoord0_only, ps_texcoords_packed, 64, 191},
  };
  int failures = 0;
  for (auto &c : cases) {
    ID3DBlob *vsb = build(c.vs, "vs_5_0"), *psb = build(c.ps, "ps_5_0");
    ID3D11VertexShader *vs = nullptr;
    ID3D11PixelShader *ps = nullptr;
    if (!vsb || !psb || FAILED(dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), nullptr, &vs)) ||
        FAILED(dev->CreatePixelShader(psb->GetBufferPointer(), psb->GetBufferSize(), nullptr, &ps))) {
      printf("  %-24s FAIL (shaders not made)\n", c.name);
      failures++;
      continue;
    }
    const float clear[4] = {1, 0, 1, 0}; // magenta, alpha 0: nothing drawn
    ctx->ClearRenderTargetView(rtv, clear);
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->RSSetViewports(1, &vp);
    ctx->IASetInputLayout(nullptr);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->VSSetShader(vs, nullptr, 0);
    ctx->PSSetShader(ps, nullptr, 0);
    ctx->Draw(3, 0);
    ctx->CopyResource(readback, target);
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &m))) {
      printf("  %-24s FAIL (no readback)\n", c.name);
      failures++;
      continue;
    }
    const unsigned char *px = (const unsigned char *)m.pData + 32 * m.RowPitch + 32 * 4;
    bool drawn = px[2] >= 126 && px[2] <= 130 && px[3] == 255;
    bool values = abs(px[0] - c.want_r) <= 2 && abs(px[1] - c.want_g) <= 2;
    bool ok = (drawn && values) || (c.not_drawn_ok && !drawn);
    printf("  %-24s %s (pixel %u %u %u %u)%s\n", c.name, ok ? "ok" : "FAIL", px[0], px[1], px[2], px[3],
           drawn ? (values ? "" : " drawn, wrong values") : (c.not_drawn_ok ? " not drawn, as in 3.0.2" : " not drawn"));
    if (!ok)
      failures++;
    ctx->Unmap(readback, 0);
    vs->Release();
    ps->Release();
    vsb->Release();
    psb->Release();
  }
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
