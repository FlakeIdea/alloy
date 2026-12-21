// Alloy engine test: effects (fx_4_0 / fx_5_0) whose passes compile their shaders, the way game UI libraries build
// their renderer at start (players' reports, City Car Driving: "Unsupported assignment type for state VertexShader").
// Wine's built-in compiler must build the effect with its shaders, the shaders must find the effect's variables
// where the effect has them, and they must draw correctly with Alloy's DirectX 11 engine.
// Prints "RESULT: PASS" or "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o fxcompile.exe fxcompile.cpp -ld3d11 -ldxguid
#include <windows.h>
#include <d3d10.h>
#include <d3d11.h>
#include <d3d11shader.h>
#include <d3dcompiler.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

static const char effect_source[] = R"(
matrix ModelMatrix;
matrix ViewProjection;
Texture2D Picture;
bool UsePicture;

SamplerState PictureSampler
{
    Filter = MIN_MAG_MIP_LINEAR;
    AddressU = Clamp;
    AddressV = Clamp;
};

struct VertexIn
{
    float3 position : POSITION;
    float4 colour : COLOR;
    float2 uv : TEXCOORD;
};

struct VertexOut
{
    float4 position : SV_Position;
    float4 colour : COLOR;
    float2 uv : TEXCOORD;
};

DepthStencilState NoDepth
{
    DepthEnable = FALSE;
    DepthWriteMask = ZERO;
};

BlendState AlphaBlend
{
    AlphaToCoverageEnable = false;
    BlendEnable[0] = true;
    SrcBlend = SRC_ALPHA;
    DestBlend = INV_SRC_ALPHA;
};

RasterizerState NoCull
{
    CullMode = None;
};

VertexOut VertexMain(VertexIn input)
{
    VertexOut output = (VertexOut)0;
    output.position = mul(float4(input.position, 1), ModelMatrix);
    output.position = mul(output.position, ViewProjection);
    output.colour = input.colour;
    output.uv = input.uv;
    return output;
}

float4 PixelMain(VertexOut input) : SV_Target
{
    if (UsePicture)
        return Picture.Sample(PictureSampler, input.uv) * input.colour;
    return input.colour;
}

technique10 Draw10
{
    pass P0
    {
        SetVertexShader(CompileShader(vs_4_0, VertexMain()));
        SetGeometryShader(NULL);
        SetPixelShader(CompileShader(ps_4_0, PixelMain()));
        SetDepthStencilState(NoDepth, 0);
        SetBlendState(AlphaBlend, float4(0.0f, 0.0f, 0.0f, 0.0f), 0xFFFFFFFF);
        SetRasterizerState(NoCull);
    }
}
)";

static const char technique11_source[] = R"(
technique11 Draw11
{
    pass P0
    {
        SetVertexShader(CompileShader(vs_5_0, VertexMain()));
        SetPixelShader(CompileShader(ps_5_0, PixelMain()));
    }
}
)";

typedef HRESULT(WINAPI *CompileFn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *, ID3DInclude *,
                                   const char *, const char *, UINT, UINT, ID3DBlob **, ID3DBlob **);
typedef HRESULT(WINAPI *ReflectFn)(const void *, SIZE_T, REFIID, void **);

static CompileFn compile;
static ReflectFn reflect;
static int failures;

static void fail(const char *what) {
  printf("FAILED: %s\n", what);
  failures++;
}

struct Shader {
  std::vector<unsigned char> code;
  bool pixel;
};

// The shaders the effect carries: each is its size, then a DXBC container.
static std::vector<Shader> find_shaders(const unsigned char *data, size_t size) {
  std::vector<Shader> shaders;
  for (size_t i = 4; i + 32 <= size; i += 1) {
    if (memcmp(data + i, "DXBC", 4))
      continue;
    uint32_t stored, total;
    memcpy(&stored, data + i - 4, 4);
    memcpy(&total, data + i + 24, 4);
    if (stored != total || i + total > size)
      continue;
    Shader s;
    s.code.assign(data + i, data + i + total);
    s.pixel = false;
    shaders.push_back(s);
    i += total - 1;
  }
  return shaders;
}

// Compiles an effect and checks what the compiler made. Returns its shaders.
static std::vector<Shader> check_effect(const char *name, const char *source, const char *profile, unsigned want_shaders,
                                        unsigned want_inline) {
  std::vector<Shader> none;
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(source, strlen(source), name, nullptr, nullptr, nullptr, profile, 0, 0, &blob, &errors);
  printf("%s (%s): 0x%08lx\n", name, profile, (unsigned long)hr);
  if (errors) {
    printf("  messages: %.*s\n", (int)errors->GetBufferSize(), (const char *)errors->GetBufferPointer());
    errors->Release();
  }
  if (FAILED(hr) || !blob) {
    fail("the effect didn't compile");
    return none;
  }
  // fx_4_x effects come in a DXBC container, as an "FX10" part; fx_5_0 effects come as they are.
  const unsigned char *fx = (const unsigned char *)blob->GetBufferPointer();
  if (!memcmp(fx, "DXBC", 4)) {
    uint32_t parts, offset;
    memcpy(&parts, fx + 28, 4);
    for (uint32_t i = 0; i < parts; i++) {
      memcpy(&offset, fx + 32 + 4 * i, 4);
      if (!memcmp(fx + offset, "FX10", 4)) {
        fx += offset + 8;
        break;
      }
    }
  }
  const uint32_t *header = (const uint32_t *)fx;
  size_t header_size = profile[3] == '5' ? 24 * 4 : 19 * 4;
  unsigned techniques = header[7], unstructured = header[8], shaders = header[17], inline_shaders = header[18];
  printf("  version 0x%08x, %u techniques, %u shaders, %u of them in passes\n", header[0], techniques, shaders,
         inline_shaders);
  if (shaders != want_shaders || inline_shaders != want_inline)
    fail("the effect doesn't count its shaders right");
  std::vector<Shader> found = find_shaders(fx + header_size, unstructured);
  printf("  shaders in the effect: %zu\n", found.size());
  if (found.size() != want_shaders)
    fail("the effect doesn't carry its shaders");

  for (auto &s : found) {
    ID3D11ShaderReflection *r = nullptr;
    if (FAILED(reflect(s.code.data(), s.code.size(), IID_ID3D11ShaderReflection, (void **)&r))) {
      fail("a shader can't be read back");
      continue;
    }
    D3D11_SHADER_DESC d;
    r->GetDesc(&d);
    unsigned type = (d.Version >> 16) & 0xffff; // 0 = pixel shader, 1 = vertex shader
    s.pixel = type == 0;
    printf("  %s shader %u.%u, %u bytes:", s.pixel ? "pixel" : "vertex", (d.Version >> 4) & 0xf,
           d.Version & 0xf, (unsigned)s.code.size());
    ID3D11ShaderReflectionConstantBuffer *cb = r->GetConstantBufferByName("$Globals");
    D3D11_SHADER_BUFFER_DESC bd;
    if (cb && SUCCEEDED(cb->GetDesc(&bd))) {
      for (UINT v = 0; v < bd.Variables; v++) {
        D3D11_SHADER_VARIABLE_DESC vd;
        cb->GetVariableByIndex(v)->GetDesc(&vd);
        printf(" %s@%u", vd.Name, vd.StartOffset);
        // Every shader must see the effect's variables where the effect keeps them.
        unsigned want = !strcmp(vd.Name, "ModelMatrix") ? 0 : !strcmp(vd.Name, "ViewProjection") ? 64 : 128;
        if (vd.StartOffset != want)
          fail("a variable isn't where the effect keeps it");
      }
    }
    printf("\n");
    r->Release();
  }
  blob->Release();
  return found;
}

static bool draw_and_check(const std::vector<Shader> &shaders) {
  const Shader *vs = nullptr, *ps = nullptr;
  for (auto &s : shaders)
    (s.pixel ? ps : vs) = &s;
  if (!vs || !ps) {
    fail("no vertex and pixel shader to draw with");
    return false;
  }
  ID3D11Device *dev = nullptr;
  ID3D11DeviceContext *ctx = nullptr;
  D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
  if (FAILED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, &level, 1, D3D11_SDK_VERSION, &dev,
                               nullptr, &ctx))) {
    fail("D3D11CreateDevice");
    return false;
  }
  ID3D11VertexShader *v = nullptr;
  ID3D11PixelShader *p = nullptr;
  if (FAILED(dev->CreateVertexShader(vs->code.data(), vs->code.size(), nullptr, &v)) ||
      FAILED(dev->CreatePixelShader(ps->code.data(), ps->code.size(), nullptr, &p))) {
    fail("the engine refused the effect's shaders");
    return false;
  }
  D3D11_INPUT_ELEMENT_DESC layout[] = {
      {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
      {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
      {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 28, D3D11_INPUT_PER_VERTEX_DATA, 0},
  };
  ID3D11InputLayout *il = nullptr;
  if (FAILED(dev->CreateInputLayout(layout, 3, vs->code.data(), vs->code.size(), &il))) {
    fail("CreateInputLayout");
    return false;
  }
  struct Vertex {
    float x, y, z, r, g, b, a, u, v;
  } quad[6] = {
      {-1, -1, 0, 0, 1, 0, 1, 0, 1}, {-1, 1, 0, 0, 1, 0, 1, 0, 0}, {1, 1, 0, 0, 1, 0, 1, 1, 0},
      {-1, -1, 0, 0, 1, 0, 1, 0, 1}, {1, 1, 0, 0, 1, 0, 1, 1, 0},  {1, -1, 0, 0, 1, 0, 1, 1, 1},
  };
  D3D11_BUFFER_DESC bd = {sizeof(quad), D3D11_USAGE_DEFAULT, D3D11_BIND_VERTEX_BUFFER, 0, 0, 0};
  D3D11_SUBRESOURCE_DATA init = {quad, 0, 0};
  ID3D11Buffer *vb = nullptr, *cb = nullptr;
  dev->CreateBuffer(&bd, &init, &vb);
  // The effect's $Globals: two matrices (identity, so the quad covers the target) and the bool.
  float globals[36] = {};
  for (int m = 0; m < 2; m++)
    for (int i = 0; i < 4; i++)
      globals[m * 16 + i * 5] = 1.0f;
  D3D11_BUFFER_DESC cd = {sizeof(globals), D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER, 0, 0, 0};
  dev->CreateBuffer(&cd, nullptr, &cb);

  D3D11_TEXTURE2D_DESC td = {};
  td.Width = td.Height = 16;
  td.MipLevels = td.ArraySize = 1;
  td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  td.SampleDesc.Count = 1;
  td.Usage = D3D11_USAGE_DEFAULT;
  td.BindFlags = D3D11_BIND_RENDER_TARGET;
  ID3D11Texture2D *target = nullptr, *picture = nullptr, *readback = nullptr;
  dev->CreateTexture2D(&td, nullptr, &target);
  ID3D11RenderTargetView *rtv = nullptr;
  dev->CreateRenderTargetView(target, nullptr, &rtv);

  // A picture of one colour, so sampling it anywhere gives that colour.
  unsigned pixels[16 * 16];
  for (auto &px : pixels)
    px = 0xff4080ffu; // r=255 g=128 b=64 a=255
  td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  D3D11_SUBRESOURCE_DATA pic = {pixels, 16 * 4, 0};
  dev->CreateTexture2D(&td, &pic, &picture);
  ID3D11ShaderResourceView *srv = nullptr;
  dev->CreateShaderResourceView(picture, nullptr, &srv);
  D3D11_SAMPLER_DESC sd = {};
  sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
  sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
  sd.MaxLOD = D3D11_FLOAT32_MAX;
  ID3D11SamplerState *sampler = nullptr;
  dev->CreateSamplerState(&sd, &sampler);

  td.Usage = D3D11_USAGE_STAGING;
  td.BindFlags = 0;
  td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  dev->CreateTexture2D(&td, nullptr, &readback);

  UINT stride = sizeof(Vertex), offset = 0;
  D3D11_VIEWPORT vp = {0, 0, 16, 16, 0, 1};
  bool ok = true;
  for (int use_picture = 0; use_picture < 2; use_picture++) {
    ((unsigned *)globals)[32] = use_picture ? ~0u : 0u;
    ctx->UpdateSubresource(cb, 0, nullptr, globals, 0, 0);
    float clear[4] = {0, 0, 0, 0};
    ctx->ClearRenderTargetView(rtv, clear);
    ctx->OMSetRenderTargets(1, &rtv, nullptr);
    ctx->RSSetViewports(1, &vp);
    ctx->IASetInputLayout(il);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->IASetVertexBuffers(0, 1, &vb, &stride, &offset);
    ctx->VSSetShader(v, nullptr, 0);
    ctx->PSSetShader(p, nullptr, 0);
    ctx->VSSetConstantBuffers(0, 1, &cb);
    ctx->PSSetConstantBuffers(0, 1, &cb);
    ctx->PSSetShaderResources(0, 1, &srv);
    ctx->PSSetSamplers(0, 1, &sampler);
    ctx->Draw(6, 0);
    ctx->CopyResource(readback, target);
    D3D11_MAPPED_SUBRESOURCE m;
    if (FAILED(ctx->Map(readback, 0, D3D11_MAP_READ, 0, &m))) {
      fail("Map");
      return false;
    }
    unsigned got = ((unsigned *)((char *)m.pData + 8 * m.RowPitch))[8];
    ctx->Unmap(readback, 0);
    // Green vertices: alone, green; times the picture, its green half.
    unsigned want = use_picture ? 0xff008000u : 0xff00ff00u;
    int dg = (int)((got >> 8) & 0xff) - (int)((want >> 8) & 0xff);
    bool good = (got & 0xff) <= 1 && ((got >> 16) & 0xff) <= 1 && dg >= -2 && dg <= 2 && (got >> 24) == 0xff;
    printf("drawn %s the picture: 0x%08x (want about 0x%08x) %s\n", use_picture ? "with" : "without", got, want,
           good ? "ok" : "WRONG");
    if (!good) {
      fail("the effect's shaders drew the wrong colour");
      ok = false;
    }
  }
  return ok;
}

// Wine's own DirectX 10 effects framework reads fx_4_0 effects: the pass must have its shaders and apply.
static void check_d3d10_effect(const char *source, const char *technique) {
  typedef HRESULT(WINAPI * CreateDevice10)(IDXGIAdapter *, D3D10_DRIVER_TYPE, HMODULE, UINT, UINT, ID3D10Device **);
  typedef HRESULT(WINAPI * CreateEffect10)(void *, SIZE_T, UINT, ID3D10Device *, ID3D10EffectPool *, ID3D10Effect **);
  HMODULE d3d10 = LoadLibraryA("d3d10.dll");
  auto create_device = d3d10 ? (CreateDevice10)GetProcAddress(d3d10, "D3D10CreateDevice") : nullptr;
  auto create_effect = d3d10 ? (CreateEffect10)GetProcAddress(d3d10, "D3D10CreateEffectFromMemory") : nullptr;
  ID3D10Device *device = nullptr;
  if (!create_device || !create_effect ||
      FAILED(create_device(nullptr, D3D10_DRIVER_TYPE_HARDWARE, nullptr, 0, D3D10_SDK_VERSION, &device))) {
    printf("DirectX 10 effects: no DirectX 10 device here, skipped\n");
    return;
  }
  ID3DBlob *blob = nullptr;
  if (FAILED(compile(source, strlen(source), "effect", nullptr, nullptr, nullptr, "fx_4_0", 0, 0, &blob, nullptr))) {
    fail("fx_4_0 effect for DirectX 10");
    return;
  }
  ID3D10Effect *effect = nullptr;
  HRESULT hr = create_effect(blob->GetBufferPointer(), blob->GetBufferSize(), 0, device, nullptr, &effect);
  printf("DirectX 10 effect from it (%s): 0x%08lx\n", technique, (unsigned long)hr);
  if (FAILED(hr)) {
    fail("DirectX 10 couldn't read the effect");
    return;
  }
  ID3D10EffectPass *pass = effect->GetTechniqueByName(technique)->GetPassByIndex(0);
  D3D10_PASS_SHADER_DESC vs = {}, ps = {};
  pass->GetVertexShaderDesc(&vs);
  pass->GetPixelShaderDesc(&ps);
  ID3D10VertexShader *v = nullptr;
  ID3D10PixelShader *p = nullptr;
  if (vs.pShaderVariable)
    vs.pShaderVariable->GetVertexShader(vs.ShaderIndex, &v);
  if (ps.pShaderVariable)
    ps.pShaderVariable->GetPixelShader(ps.ShaderIndex, &p);
  D3D10_PASS_DESC pd = {};
  pass->GetDesc(&pd);
  hr = pass->Apply(0);
  printf("  pass: vertex shader %s, pixel shader %s, input signature %u bytes, Apply 0x%08lx\n", v ? "yes" : "NO",
         p ? "yes" : "NO", (unsigned)pd.IAInputSignatureSize, (unsigned long)hr);
  if (!v || !p || !pd.IAInputSignatureSize || FAILED(hr))
    fail("the DirectX 10 effect's pass has no shaders");
  ID3D10EffectVariable *flag = effect->GetVariableByName("UsePicture");
  if (!flag || !flag->IsValid())
    fail("the DirectX 10 effect lost its variables");
  if (v)
    v->Release();
  if (p)
    p->Release();
  effect->Release();
  blob->Release();
  device->Release();
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  HMODULE dll = LoadLibraryA("d3dcompiler_47.dll");
  compile = dll ? (CompileFn)GetProcAddress(dll, "D3DCompile") : nullptr;
  reflect = dll ? (ReflectFn)GetProcAddress(dll, "D3DReflect") : nullptr;
  if (!compile || !reflect) {
    printf("FAILED: no d3dcompiler_47\nRESULT: FAIL\n");
    return 1;
  }

  check_effect("effect", effect_source, "fx_4_0", 2, 2);
  check_d3d10_effect(effect_source, "Draw10");
  std::string both = std::string(effect_source) + technique11_source;
  std::vector<Shader> shaders = check_effect("effect", both.c_str(), "fx_5_0", 4, 4);

  // Shaders kept in variables and set by name in a pass: each variable carries its compiled shader.
  std::string variables = std::string(effect_source) + R"(
VertexShader MainVS = CompileShader(vs_4_0, VertexMain());
PixelShader MainPS = CompileShader(ps_4_0, PixelMain());
technique10 DrawWithVariables
{
    pass P0
    {
        SetVertexShader(MainVS);
        SetGeometryShader(NULL);
        SetPixelShader(MainPS);
    }
}
)";
  check_effect("effect with shader variables", variables.c_str(), "fx_4_0", 4, 2);
  check_d3d10_effect(variables.c_str(), "DrawWithVariables");
  check_effect("effect with shader variables", variables.c_str(), "fx_5_0", 4, 2);

  // Draw with the technique11 pass's shaders (the last two).
  if (shaders.size() >= 2) {
    std::vector<Shader> pass(shaders.end() - 2, shaders.end());
    draw_and_check(pass);
  }

  // A pass that turns a stage off with NULL, and one with only states: both must compile.
  static const char null_source[] = R"(
RasterizerState NoCull { CullMode = None; };
technique10 T { pass P { SetGeometryShader(NULL); SetRasterizerState(NoCull); } }
)";
  {
    ID3DBlob *b = nullptr, *e = nullptr;
    HRESULT h = compile(null_source, strlen(null_source), "null", nullptr, nullptr, nullptr, "fx_4_0", 0, 0, &b, &e);
    printf("NULL geometry shader: 0x%08lx%s\n", (unsigned long)h, SUCCEEDED(h) ? ", ok" : "");
    if (e) {
      printf("  messages: %.*s\n", (int)e->GetBufferSize(), (const char *)e->GetBufferPointer());
      e->Release();
    }
    if (FAILED(h))
      fail("a NULL shader in a pass didn't compile");
    if (b)
      b->Release();
  }

  // A pass whose shader takes a uniform argument isn't supported yet: the compiler must say so, not crash.
  static const char uniform_source[] = R"(
float4 Tinted(uniform float strength) : SV_Target { return float4(strength, 0, 0, 1); }
technique10 T { pass P { SetPixelShader(CompileShader(ps_4_0, Tinted(0.5))); } }
)";
  ID3DBlob *blob = nullptr, *errors = nullptr;
  HRESULT hr = compile(uniform_source, strlen(uniform_source), "uniform", nullptr, nullptr, nullptr, "fx_4_0", 0, 0,
                       &blob, &errors);
  printf("uniform argument (not supported yet): 0x%08lx%s\n", (unsigned long)hr, FAILED(hr) ? ", refused, ok" : "");
  if (errors)
    errors->Release();
  if (blob)
    blob->Release();

  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
