// Alloy engine test: draws whose pipeline Metal refuses. Direct3D 11 accepts a pipeline whose vertex shader writes
// TEXCOORD0 as uint while the pixel shader reads it as float; Metal refuses it ("mismatching vertex shader output
// type"), and the engine can't make it. The engine set no pipeline for such draws but still encoded them, so Metal drew
// them with the pass's previous pipeline: another draw's shaders on this draw's vertices and resources (stray shapes
// and colours in games), or with no pipeline when it came first in the pass. Such draws must be left out instead.
//
// An 80x16 target in five 16-pixel strips, cleared to magenta with alpha 0 ("not drawn"), drawn in two passes:
//   pass 1: green Draw | refused Draw | refused DrawIndexed | refused DrawInstancedIndirect | blue DrawInstanced
//   pass 2: refused Draw (first in the pass) | green Draw | refused DrawIndexedInstanced | blue DrawIndexed | nothing
// A refused strip passes when it isn't drawn, or is drawn with its own shaders (what Windows does: 64 191 128 255);
// drawn green or blue (another draw's shaders) fails. The green and blue strips must be drawn. Prints "RESULT: PASS" or
// "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o refusedpso.exe refusedpso.cpp -ld3d11
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
static CompileFn compile;

static const char *vs_float_texcoord = R"(
struct Out { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  float2 p = float2((id << 1) & 2, id & 2);
  o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
  o.tc = float4(0.25, 0.75, 0, 0);
  return o;
})";
static const char *vs_uint_texcoord = R"(
struct Out { float4 pos : SV_Position; uint4 tc : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  float2 p = float2((id << 1) & 2, id & 2);
  o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
  o.tc = asuint(float4(0.25, 0.75, 0, 0));
  return o;
})";
static const char *ps_green = R"(
struct In { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
float4 main(In i) : SV_Target { return float4(0, 1, 0, 1); })";
static const char *ps_blue = R"(
struct In { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
float4 main(In i) : SV_Target { return float4(0, 0, 1, 1); })";
static const char *ps_reads_float = R"(
struct In { float4 pos : SV_Position; float4 tc : TEXCOORD0; };
float4 main(In i) : SV_Target { return float4(i.tc.xy, 0.5, 1); })";

static ID3DBlob *build(const char *src, const char *profile) {
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(src, strlen(src), "refusedpso", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
  if (errors) {
    printf("  compiler: %.*s\n", (int)errors->GetBufferSize(), (const char *)errors->GetBufferPointer());
    errors->Release();
  }
  return SUCCEEDED(hr) ? blob : nullptr;
}

enum Want { Green, Blue, Refused, Untouched };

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
  ID3DBlob *vsf = build(vs_float_texcoord, "vs_5_0"), *vsu = build(vs_uint_texcoord, "vs_5_0");
  ID3DBlob *psg = build(ps_green, "ps_5_0"), *psb = build(ps_blue, "ps_5_0"), *psr = build(ps_reads_float, "ps_5_0");
  ID3D11VertexShader *vs_float = nullptr, *vs_uint = nullptr;
  ID3D11PixelShader *green = nullptr, *blue = nullptr, *reads_float = nullptr;
  if (!vsf || !vsu || !psg || !psb || !psr ||
      FAILED(dev->CreateVertexShader(vsf->GetBufferPointer(), vsf->GetBufferSize(), nullptr, &vs_float)) ||
      FAILED(dev->CreateVertexShader(vsu->GetBufferPointer(), vsu->GetBufferSize(), nullptr, &vs_uint)) ||
      FAILED(dev->CreatePixelShader(psg->GetBufferPointer(), psg->GetBufferSize(), nullptr, &green)) ||
      FAILED(dev->CreatePixelShader(psb->GetBufferPointer(), psb->GetBufferSize(), nullptr, &blue)) ||
      FAILED(dev->CreatePixelShader(psr->GetBufferPointer(), psr->GetBufferSize(), nullptr, &reads_float))) {
    printf("FAILED: shaders not made\nRESULT: FAIL\n");
    return 1;
  }

  D3D11_TEXTURE2D_DESC td = {};
  td.Width = 80;
  td.Height = 16;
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

  const unsigned short indices[3] = {0, 1, 2};
  D3D11_BUFFER_DESC bd = {sizeof(indices), D3D11_USAGE_IMMUTABLE, D3D11_BIND_INDEX_BUFFER, 0, 0, 0};
  D3D11_SUBRESOURCE_DATA init = {indices, 0, 0};
  ID3D11Buffer *ib = nullptr, *args = nullptr;
  dev->CreateBuffer(&bd, &init, &ib);
  const UINT draw_args[4] = {3, 1, 0, 0}; // vertices, instances, first vertex, first instance
  bd = {sizeof(draw_args), D3D11_USAGE_DEFAULT, 0, 0, D3D11_RESOURCE_MISC_DRAWINDIRECT_ARGS, 0};
  init = {draw_args, 0, 0};
  dev->CreateBuffer(&bd, &init, &args);
  if (!target || !readback || !rtv || !ib || !args) {
    printf("FAILED: resources not made\nRESULT: FAIL\n");
    return 1;
  }

  auto strip = [&](int s) {
    D3D11_VIEWPORT vp = {16.0f * s, 0, 16, 16, 0, 1};
    ctx->RSSetViewports(1, &vp);
  };
  auto use = [&](ID3D11VertexShader *vs, ID3D11PixelShader *ps) {
    ctx->VSSetShader(vs, nullptr, 0);
    ctx->PSSetShader(ps, nullptr, 0);
  };
  auto start_pass = [&]() {
    const float clear[4] = {1, 0, 1, 0};
    ctx->ClearRenderTargetView(rtv, clear);
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->IASetInputLayout(nullptr);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->IASetIndexBuffer(ib, DXGI_FORMAT_R16_UINT, 0);
  };
  int failures = 0;
  auto check = [&](const char *pass, const Want want[5], const char *const names[5]) {
    ctx->CopyResource(readback, target);
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &m))) {
      printf("  %s: FAIL (no readback)\n", pass);
      failures++;
      return;
    }
    for (int s = 0; s < 5; s++) {
      const unsigned char *px = (const unsigned char *)m.pData + 8 * m.RowPitch + (16 * s + 8) * 4;
      auto is = [&](int r, int g, int b, int a) {
        return abs(px[0] - r) <= 2 && abs(px[1] - g) <= 2 && abs(px[2] - b) <= 2 && abs(px[3] - a) <= 2;
      };
      bool untouched = is(255, 0, 255, 0);
      bool ok;
      const char *seen;
      switch (want[s]) {
      case Green: ok = is(0, 255, 0, 255); seen = ok ? "green" : "not green"; break;
      case Blue: ok = is(0, 0, 255, 255); seen = ok ? "blue" : "not blue"; break;
      case Untouched: ok = untouched; seen = ok ? "not drawn" : "drawn"; break;
      default:
        ok = untouched || is(64, 191, 128, 255);
        seen = untouched ? "left out" : ok ? "drawn with its own shaders"
                         : is(0, 255, 0, 255) || is(0, 0, 255, 255) ? "drawn with another draw's shaders" : "drawn wrong";
      }
      printf("  %s strip %d %-34s %s (pixel %u %u %u %u, %s)\n", pass, s, names[s], ok ? "ok" : "FAIL", px[0], px[1],
             px[2], px[3], seen);
      if (!ok)
        failures++;
    }
    ctx->Unmap(readback, 0);
  };

  start_pass();
  strip(0); use(vs_float, green); ctx->Draw(3, 0);
  strip(1); use(vs_uint, reads_float); ctx->Draw(3, 0);
  strip(2); ctx->DrawIndexed(3, 0, 0);
  strip(3); ctx->DrawInstancedIndirect(args, 0);
  strip(4); use(vs_float, blue); ctx->DrawInstanced(3, 1, 0, 0);
  const Want want1[5] = {Green, Refused, Refused, Refused, Blue};
  const char *const names1[5] = {"green Draw", "refused Draw", "refused DrawIndexed", "refused DrawInstancedIndirect",
                                 "blue DrawInstanced"};
  check("pass 1", want1, names1);

  start_pass();
  strip(0); use(vs_uint, reads_float); ctx->Draw(3, 0);
  strip(1); use(vs_float, green); ctx->Draw(3, 0);
  strip(2); use(vs_uint, reads_float); ctx->DrawIndexedInstanced(3, 1, 0, 0, 0);
  strip(3); use(vs_float, blue); ctx->DrawIndexed(3, 0, 0);
  const Want want2[5] = {Refused, Green, Refused, Blue, Untouched};
  const char *const names2[5] = {"refused Draw, first in the pass", "green Draw", "refused DrawIndexedInstanced",
                                 "blue DrawIndexed", "(no draw)"};
  check("pass 2", want2, names2);

  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
