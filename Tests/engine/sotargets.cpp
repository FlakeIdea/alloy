// Alloy engine test: stream output after a geometry shader draw. The engine emulates stream output from a vertex
// shader (CreateGeometryShaderWithStreamOutput with a vertex shader, no rasterized stream: Unity's GPU skinning, KSP)
// by having the vertex shader write to the targets, which it binds at the next draw that uses them. A draw with a real
// geometry shader while targets were bound (they stay bound in Direct3D until the game unbinds them) took that turn
// without binding anything, so the next stream output draw in the pass wrote through the targets bound before: into
// the previous target here, or through no binding at all when none was bound earlier in the pass. The log also had
// "unimplemented stream output from geometry pipeline" for each such draw (KSP: 1774 lines in 7 minutes).
//
// One pass: stream output into A (values 1), the targets changed to B, a geometry shader draw (green, so it is seen to
// draw), stream output into B (values 2). A must hold the first values and B the second; with the fault, B stays empty
// and A holds the second values. A is bound in the pass before the fault, so even the faulty engine writes to memory
// that is there. Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o sotargets.exe sotargets.cpp -ld3d11
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstring>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
static CompileFn compile;

static const char *vs_stream_1 = R"(
struct Out { float4 pos : SV_Position; float4 val : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  o.pos = float4(0, 0, 0, 1);
  o.val = float4(id, id * 2, id * 3, 1);
  return o;
})";
static const char *vs_stream_2 = R"(
struct Out { float4 pos : SV_Position; float4 val : TEXCOORD0; };
Out main(uint id : SV_VertexID) {
  Out o;
  o.pos = float4(0, 0, 0, 1);
  o.val = float4(id + 10, id * 2 + 10, id * 3 + 10, 2);
  return o;
})";
static const char *vs_point = R"(
struct Out { float4 pos : SV_Position; };
Out main(uint id : SV_VertexID) { Out o; o.pos = float4(0, 0, 0, 1); return o; })";
static const char *gs_cover = R"(
struct V { float4 pos : SV_Position; };
[maxvertexcount(3)]
void main(point V p[1], inout TriangleStream<V> s) {
  V v;
  v.pos = float4(-1, -1, 0, 1); s.Append(v);
  v.pos = float4(-1, 3, 0, 1); s.Append(v);
  v.pos = float4(3, -1, 0, 1); s.Append(v);
})";
static const char *ps_green = R"(
float4 main(float4 pos : SV_Position) : SV_Target { return float4(0, 1, 0, 1); })";

static ID3DBlob *build(const char *src, const char *profile) {
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(src, strlen(src), "sotargets", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
  if (errors) {
    printf("  compiler: %.*s\n", (int)errors->GetBufferSize(), (const char *)errors->GetBufferPointer());
    errors->Release();
  }
  return SUCCEEDED(hr) ? blob : nullptr;
}

static bool check(const char *name, ID3D11DeviceContext *ctx, ID3D11Buffer *staging, float add, float marker) {
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  if (FAILED(ctx->Map(staging, 0, D3D11_MAP_READ, 0, &mapped))) {
    printf("%s: not read\n", name);
    return false;
  }
  const float *v = (const float *)mapped.pData;
  bool ok = true;
  printf("%s:", name);
  for (int i = 0; i < 4; i++) {
    const float *e = v + i * 4;
    printf(" (%g %g %g %g)", e[0], e[1], e[2], e[3]);
    if (e[0] != i + add || e[1] != i * 2 + add || e[2] != i * 3 + add || e[3] != marker)
      ok = false;
  }
  printf(" %s\n", ok ? "ok" : "WRONG");
  ctx->Unmap(staging, 0);
  return ok;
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
  ID3DBlob *b1 = build(vs_stream_1, "vs_5_0"), *b2 = build(vs_stream_2, "vs_5_0"), *bp = build(vs_point, "vs_5_0");
  ID3DBlob *bg = build(gs_cover, "gs_5_0"), *bps = build(ps_green, "ps_5_0");
  const D3D11_SO_DECLARATION_ENTRY decl[1] = {{0, "TEXCOORD", 0, 0, 4, 0}};
  const UINT stride = 16;
  ID3D11VertexShader *vs1 = nullptr, *vs2 = nullptr, *vsp = nullptr;
  ID3D11GeometryShader *so1 = nullptr, *so2 = nullptr, *gs = nullptr;
  ID3D11PixelShader *green = nullptr;
  if (!b1 || !b2 || !bp || !bg || !bps ||
      FAILED(dev->CreateVertexShader(b1->GetBufferPointer(), b1->GetBufferSize(), nullptr, &vs1)) ||
      FAILED(dev->CreateVertexShader(b2->GetBufferPointer(), b2->GetBufferSize(), nullptr, &vs2)) ||
      FAILED(dev->CreateVertexShader(bp->GetBufferPointer(), bp->GetBufferSize(), nullptr, &vsp)) ||
      FAILED(dev->CreateGeometryShaderWithStreamOutput(b1->GetBufferPointer(), b1->GetBufferSize(), decl, 1, &stride,
                                                       1, D3D11_SO_NO_RASTERIZED_STREAM, nullptr, &so1)) ||
      FAILED(dev->CreateGeometryShaderWithStreamOutput(b2->GetBufferPointer(), b2->GetBufferSize(), decl, 1, &stride,
                                                       1, D3D11_SO_NO_RASTERIZED_STREAM, nullptr, &so2)) ||
      FAILED(dev->CreateGeometryShader(bg->GetBufferPointer(), bg->GetBufferSize(), nullptr, &gs)) ||
      FAILED(dev->CreatePixelShader(bps->GetBufferPointer(), bps->GetBufferSize(), nullptr, &green))) {
    printf("FAILED: shaders not made\nRESULT: FAIL\n");
    return 1;
  }

  D3D11_TEXTURE2D_DESC td = {};
  td.Width = td.Height = 16;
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

  // Room for 16 vertices; the draws write 4.
  D3D11_BUFFER_DESC bd = {256, D3D11_USAGE_DEFAULT, D3D11_BIND_STREAM_OUTPUT, 0, 0, 0};
  ID3D11Buffer *a = nullptr, *b = nullptr, *read_a = nullptr, *read_b = nullptr;
  dev->CreateBuffer(&bd, nullptr, &a);
  dev->CreateBuffer(&bd, nullptr, &b);
  bd = {256, D3D11_USAGE_STAGING, 0, D3D11_CPU_ACCESS_READ, 0, 0};
  dev->CreateBuffer(&bd, nullptr, &read_a);
  dev->CreateBuffer(&bd, nullptr, &read_b);
  if (!target || !readback || !rtv || !a || !b || !read_a || !read_b) {
    printf("FAILED: resources not made\nRESULT: FAIL\n");
    return 1;
  }

  D3D11_VIEWPORT vp = {0, 0, 16, 16, 0, 1};
  ctx->RSSetViewports(1, &vp);
  ctx->OMSetRenderTargets(1, &rtv, nullptr);
  const float magenta[4] = {1, 0, 1, 0};
  ctx->ClearRenderTargetView(rtv, magenta);
  ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_POINTLIST);
  const UINT zero = 0;

  ctx->SOSetTargets(1, &a, &zero);
  ctx->VSSetShader(vs1, nullptr, 0);
  ctx->GSSetShader(so1, nullptr, 0);
  ctx->PSSetShader(nullptr, nullptr, 0);
  ctx->Draw(4, 0);

  ctx->SOSetTargets(1, &b, &zero);
  ctx->VSSetShader(vsp, nullptr, 0);
  ctx->GSSetShader(gs, nullptr, 0);
  ctx->PSSetShader(green, nullptr, 0);
  ctx->Draw(1, 0);

  ctx->VSSetShader(vs2, nullptr, 0);
  ctx->GSSetShader(so2, nullptr, 0);
  ctx->PSSetShader(nullptr, nullptr, 0);
  ctx->Draw(4, 0);

  ctx->SOSetTargets(0, nullptr, nullptr);
  ctx->GSSetShader(nullptr, nullptr, 0);
  ctx->CopyResource(read_a, a);
  ctx->CopyResource(read_b, b);
  ctx->CopyResource(readback, target);

  bool ok = check("A (first stream output)", ctx, read_a, 0, 1);
  ok = check("B (after the geometry shader draw)", ctx, read_b, 10, 2) && ok;
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  bool drawn = false;
  if (SUCCEEDED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &mapped))) {
    const unsigned char *p = (const unsigned char *)mapped.pData + 8 * mapped.RowPitch + 8 * 4;
    printf("geometry shader draw: pixel %d %d %d %d\n", p[0], p[1], p[2], p[3]);
    drawn = p[0] == 0 && p[1] == 255 && p[2] == 0 && p[3] == 255;
    ctx->Unmap(readback, 0);
  }
  if (!drawn)
    printf("the geometry shader draw didn't draw\n");
  printf(ok && drawn ? "RESULT: PASS\n" : "RESULT: FAIL\n");
  return ok && drawn ? 0 : 1;
}
