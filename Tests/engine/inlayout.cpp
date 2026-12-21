// Alloy engine test: an input layout that leaves out a vertex shader input (a player's report, Sekiro, "Certain graphics
// missing": "CreateInputLayout: Vertex shader expects TANGENT_2 but it's not in input layout element descriptors").
// Shaders share input signatures, so a vertex shader may list an input it never reads; Direct3D makes the layout
// without it. The engine refused such layouts (E_INVALIDARG), so whatever the game drew with them was missing.
//   unread input left out: the shader lists TANGENT2 but never reads it. The layout must be made, and the draw
//                          (COLOR0 from the vertex buffer) must show 64,128,192.
//   read input left out:   the shader adds TEXCOORD0 to the colour. Windows refuses this layout; an engine that
//                          makes it must read the input as 0 (64,128,192 again). Either answer passes.
// (Wine's own d3dcompiler marks every listed input as read, so here both cases take the "reads as 0" path; with
// Microsoft's compiler the first one has an empty used mask, as in the game.)
// Draws a full-screen triangle into a cleared 64x64 RGBA8 target and reads back the centre.
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o inlayout.exe inlayout.cpp -ld3d11
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstring>
#include <cstdlib>

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
static CompileFn compile;

static const char *vs_unread = R"(
struct Out { float4 pos : SV_Position; float4 color : COLOR0; };
Out main(float4 pos : POSITION0, float4 color : COLOR0, float4 tangent : TANGENT2) {
  Out o;
  o.pos = pos;
  o.color = color;
  return o;
})";
static const char *vs_read = R"(
struct Out { float4 pos : SV_Position; float4 color : COLOR0; };
Out main(float4 pos : POSITION0, float4 color : COLOR0, float4 extra : TEXCOORD0) {
  Out o;
  o.pos = pos;
  o.color = color + extra;
  return o;
})";
static const char *ps_source = R"(float4 main(float4 pos : SV_Position, float4 color : COLOR0) : SV_Target { return color; })";

static ID3DBlob *build(const char *src, const char *profile) {
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(src, strlen(src), "inlayout", nullptr, nullptr, "main", profile, 0, 0, &blob, &errors);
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
  ID3DBlob *psb = build(ps_source, "ps_5_0");
  ID3D11PixelShader *ps = nullptr;
  if (!psb || FAILED(dev->CreatePixelShader(psb->GetBufferPointer(), psb->GetBufferSize(), nullptr, &ps))) {
    printf("FAILED: pixel shader\nRESULT: FAIL\n");
    return 1;
  }
  // One full-screen triangle: position (x, y, 0, 1) and colour 64/128/192.
  struct Vertex { float pos[4]; float color[4]; } verts[3];
  const float corners[3][2] = {{-1, 1}, {3, 1}, {-1, -3}};
  for (int i = 0; i < 3; i++) {
    float v[8] = {corners[i][0], corners[i][1], 0, 1, 64 / 255.f, 128 / 255.f, 192 / 255.f, 1};
    memcpy(&verts[i], v, sizeof(v));
  }
  D3D11_BUFFER_DESC bd = {sizeof(verts), D3D11_USAGE_DEFAULT, D3D11_BIND_VERTEX_BUFFER, 0, 0, 0};
  D3D11_SUBRESOURCE_DATA init = {verts, 0, 0};
  ID3D11Buffer *vb = nullptr;
  dev->CreateBuffer(&bd, &init, &vb);
  // The layout gives POSITION0 and COLOR0 only.
  D3D11_INPUT_ELEMENT_DESC elements[2] = {
      {"POSITION", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
      {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 16, D3D11_INPUT_PER_VERTEX_DATA, 0},
  };
  struct Case {
    const char *name;
    const char *vs;
    bool must_make;
  } cases[] = {{"unread input left out", vs_unread, true}, {"read input left out", vs_read, false}};
  int failures = 0;
  D3D11_VIEWPORT vp = {0, 0, 64, 64, 0, 1};
  for (auto &c : cases) {
    ID3DBlob *vsb = build(c.vs, "vs_5_0");
    ID3D11VertexShader *vs = nullptr;
    if (!vsb || FAILED(dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), nullptr, &vs))) {
      printf("  %-22s FAIL (vertex shader not made)\n", c.name);
      failures++;
      continue;
    }
    ID3D11InputLayout *layout = nullptr;
    HRESULT hr = dev->CreateInputLayout(elements, 2, vsb->GetBufferPointer(), vsb->GetBufferSize(), &layout);
    if (FAILED(hr)) {
      bool ok = !c.must_make;
      printf("  %-22s %s (layout refused, 0x%08lx%s)\n", c.name, ok ? "ok" : "FAIL", (unsigned long)hr,
             ok ? ", as Windows does" : "");
      if (!ok)
        failures++;
      continue;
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
    const float magenta[4] = {1, 0, 1, 0};
    ctx->ClearRenderTargetView(rtv, magenta);
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->RSSetViewports(1, &vp);
    UINT stride = sizeof(Vertex), offset = 0;
    ctx->IASetVertexBuffers(0, 1, &vb, &stride, &offset);
    ctx->IASetInputLayout(layout);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->VSSetShader(vs, nullptr, 0);
    ctx->PSSetShader(ps, nullptr, 0);
    ctx->Draw(3, 0);
    ctx->CopyResource(readback, target);
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &m))) {
      printf("  %-22s FAIL (no readback)\n", c.name);
      failures++;
      continue;
    }
    const unsigned char *px = (const unsigned char *)m.pData + 32 * m.RowPitch + 32 * 4;
    bool ok = abs(px[0] - 64) <= 1 && abs(px[1] - 128) <= 1 && abs(px[2] - 192) <= 1;
    bool drawn = !(px[0] == 255 && px[1] == 0 && px[2] == 255 && px[3] == 0);
    printf("  %-22s %s (layout made, pixel %d %d %d %d)%s\n", c.name, ok ? "ok" : "FAIL", px[0], px[1], px[2], px[3],
           drawn ? "" : " not drawn");
    if (!ok)
      failures++;
    ctx->Unmap(readback, 0);
    ctx->OMSetRenderTargets(0, nullptr, nullptr);
    rtv->Release();
    target->Release();
    readback->Release();
    layout->Release();
    vs->Release();
  }
  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
