// Prints what DirectX tells a game about the graphics card: DXGI adapter, Direct3D 11 and 12 feature answers, the
// interfaces the device has, and what each texture format can do. One line per fact, so two engines' outputs can be
// compared line by line (scripts/test-engine: run it on each and diff). Not a pass/fail test.
#include <windows.h>
#include <initguid.h>
#include <d3d11_4.h>
#include <d3d12.h>
#include <dxgi1_6.h>
#include <stdio.h>

#define P(...) do { printf(__VA_ARGS__); printf("\n"); } while (0)
template <class T> static void rel(T *&p) { if (p) { p->Release(); p = nullptr; } }

static void dxgi()
{
    IDXGIFactory6 *f = nullptr;
    HRESULT hr = CreateDXGIFactory2(0, IID_PPV_ARGS(&f));
    P("dxgi.factory6 hr=%08lx", hr);
    if (!f) { IDXGIFactory1 *f1 = nullptr; P("dxgi.factory1 hr=%08lx", CreateDXGIFactory1(IID_PPV_ARGS(&f1))); return; }
    BOOL tearing = FALSE;
    hr = f->CheckFeatureSupport(DXGI_FEATURE_PRESENT_ALLOW_TEARING, &tearing, sizeof(tearing));
    P("dxgi.tearing hr=%08lx value=%d", hr, tearing);
    IUnknown *u = nullptr;
    static const struct { const char *n; GUID g; } fi[] = {
        {"IDXGIFactory2", __uuidof(IDXGIFactory2)}, {"IDXGIFactory3", __uuidof(IDXGIFactory3)},
        {"IDXGIFactory4", __uuidof(IDXGIFactory4)}, {"IDXGIFactory5", __uuidof(IDXGIFactory5)},
        {"IDXGIFactory6", __uuidof(IDXGIFactory6)}, {"IDXGIFactory7", __uuidof(IDXGIFactory7)} };
    for (auto &i : fi) { hr = f->QueryInterface(i.g, (void **)&u); P("dxgi.qi.%s %s", i.n, SUCCEEDED(hr) ? "yes" : "no"); rel(u); }
    IDXGIAdapter1 *a = nullptr;
    for (UINT n = 0; f->EnumAdapters1(n, &a) != DXGI_ERROR_NOT_FOUND; n++) {
        DXGI_ADAPTER_DESC1 d; a->GetDesc1(&d);
        P("dxgi.adapter%u vendor=%04x device=%04x subsys=%08x rev=%u flags=%u", n, d.VendorId, d.DeviceId, d.SubSysId, d.Revision, d.Flags);
        P("dxgi.adapter%u name=%ls", n, d.Description);
        P("dxgi.adapter%u vram_mb=%llu sysded_mb=%llu shared_mb=%llu", n, (unsigned long long)(d.DedicatedVideoMemory >> 20),
          (unsigned long long)(d.DedicatedSystemMemory >> 20), (unsigned long long)(d.SharedSystemMemory >> 20));
        LARGE_INTEGER v; hr = a->CheckInterfaceSupport(__uuidof(IDXGIDevice), &v);
        P("dxgi.adapter%u umd hr=%08lx version=%u.%u.%u.%u", n, hr, HIWORD(v.HighPart), LOWORD(v.HighPart), HIWORD(v.LowPart), LOWORD(v.LowPart));
        IDXGIAdapter3 *a3 = nullptr;
        if (SUCCEEDED(a->QueryInterface(IID_PPV_ARGS(&a3)))) {
            DXGI_QUERY_VIDEO_MEMORY_INFO m = {};
            hr = a3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &m);
            P("dxgi.adapter%u local hr=%08lx budget_mb=%llu", n, hr, (unsigned long long)(m.Budget >> 20));
            hr = a3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL, &m);
            P("dxgi.adapter%u nonlocal hr=%08lx budget_mb=%llu", n, hr, (unsigned long long)(m.Budget >> 20));
            rel(a3);
        } else P("dxgi.adapter%u IDXGIAdapter3 no", n);
        IDXGIAdapter4 *a4 = nullptr; P("dxgi.adapter%u IDXGIAdapter4 %s", n, SUCCEEDED(a->QueryInterface(IID_PPV_ARGS(&a4))) ? "yes" : "no"); rel(a4);
        IDXGIOutput *o = nullptr;
        for (UINT k = 0; a->EnumOutputs(k, &o) != DXGI_ERROR_NOT_FOUND; k++) {
            DXGI_OUTPUT_DESC od; o->GetDesc(&od);
            P("dxgi.adapter%u.output%u desktop=%ldx%ld attached=%d rotation=%d", n, k, od.DesktopCoordinates.right - od.DesktopCoordinates.left,
              od.DesktopCoordinates.bottom - od.DesktopCoordinates.top, od.AttachedToDesktop, od.Rotation);
            static const DXGI_FORMAT mf[] = { DXGI_FORMAT_R8G8B8A8_UNORM, DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_FORMAT_R10G10B10A2_UNORM, DXGI_FORMAT_R16G16B16A16_FLOAT, DXGI_FORMAT_R8G8B8A8_UNORM_SRGB };
            for (auto fmt : mf) { UINT c = 0; hr = o->GetDisplayModeList(fmt, 0, &c, nullptr); P("dxgi.adapter%u.output%u modes fmt=%d hr=%08lx any=%d", n, k, fmt, hr, c > 0); }
            IDXGIOutput6 *o6 = nullptr;
            if (SUCCEEDED(o->QueryInterface(IID_PPV_ARGS(&o6)))) {
                DXGI_OUTPUT_DESC1 d1; hr = o6->GetDesc1(&d1);
                P("dxgi.adapter%u.output%u desc1 hr=%08lx bits=%u colorspace=%d", n, k, hr, d1.BitsPerColor, d1.ColorSpace);
                UINT fl = 0; hr = o6->CheckHardwareCompositionSupport(&fl); P("dxgi.adapter%u.output%u hwcomposition hr=%08lx flags=%u", n, k, hr, fl);
                rel(o6);
            } else P("dxgi.adapter%u.output%u IDXGIOutput6 no", n, k);
            rel(o);
        }
        rel(a);
    }
    rel(f);
}

static const DXGI_FORMAT lastFormat = (DXGI_FORMAT)115;

static void d3d11()
{
    static const D3D_FEATURE_LEVEL want[] = { D3D_FEATURE_LEVEL_12_1, D3D_FEATURE_LEVEL_12_0, D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0 };
    ID3D11Device *dev = nullptr; ID3D11DeviceContext *ctx = nullptr; D3D_FEATURE_LEVEL got = (D3D_FEATURE_LEVEL)0;
    HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, want, 4, D3D11_SDK_VERSION, &dev, &got, &ctx);
    P("d3d11.create(12_1..11_0) hr=%08lx level=%04x", hr, got);
    if (!dev) { hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, want + 2, 2, D3D11_SDK_VERSION, &dev, &got, &ctx); P("d3d11.create(11_1..11_0) hr=%08lx level=%04x", hr, got); }
    if (!dev) return;
    IUnknown *u = nullptr;
    static const struct { const char *n; GUID g; } di[] = {
        {"ID3D11Device1", __uuidof(ID3D11Device1)}, {"ID3D11Device2", __uuidof(ID3D11Device2)}, {"ID3D11Device3", __uuidof(ID3D11Device3)},
        {"ID3D11Device4", __uuidof(ID3D11Device4)}, {"ID3D11Device5", __uuidof(ID3D11Device5)}, {"ID3D11VideoDevice", __uuidof(ID3D11VideoDevice)},
        {"ID3D10Device", __uuidof(ID3D10Device)}, {"ID3D10Device1", __uuidof(ID3D10Device1)}, {"ID3D10Multithread", __uuidof(ID3D10Multithread)},
        {"IDXGIDevice", __uuidof(IDXGIDevice)}, {"IDXGIDevice1", __uuidof(IDXGIDevice1)}, {"IDXGIDevice2", __uuidof(IDXGIDevice2)},
        {"IDXGIDevice3", __uuidof(IDXGIDevice3)}, {"IDXGIDevice4", __uuidof(IDXGIDevice4)}, {"ID3D11InfoQueue", __uuidof(ID3D11InfoQueue)},
        {"ID3D11Debug", __uuidof(ID3D11Debug)} };
    for (auto &i : di) { hr = dev->QueryInterface(i.g, (void **)&u); P("d3d11.qi.%s %s", i.n, SUCCEEDED(hr) ? "yes" : "no"); rel(u); }
    static const struct { const char *n; GUID g; } ci[] = {
        {"ID3D11DeviceContext1", __uuidof(ID3D11DeviceContext1)}, {"ID3D11DeviceContext2", __uuidof(ID3D11DeviceContext2)},
        {"ID3D11DeviceContext3", __uuidof(ID3D11DeviceContext3)}, {"ID3D11DeviceContext4", __uuidof(ID3D11DeviceContext4)},
        {"ID3D11Multithread", __uuidof(ID3D11Multithread)}, {"ID3DUserDefinedAnnotation", __uuidof(ID3DUserDefinedAnnotation)},
        {"ID3D11VideoContext", __uuidof(ID3D11VideoContext)} };
    for (auto &i : ci) { hr = ctx->QueryInterface(i.g, (void **)&u); P("d3d11.ctx.qi.%s %s", i.n, SUCCEEDED(hr) ? "yes" : "no"); rel(u); }
#define F11(id, type, fmt, ...) { type v = {}; hr = dev->CheckFeatureSupport(id, &v, sizeof(v)); P("d3d11." #id " hr=%08lx " fmt, hr, __VA_ARGS__); }
    F11(D3D11_FEATURE_THREADING, D3D11_FEATURE_DATA_THREADING, "concurrent=%d cmdlists=%d", v.DriverConcurrentCreates, v.DriverCommandLists)
    F11(D3D11_FEATURE_DOUBLES, D3D11_FEATURE_DATA_DOUBLES, "doubles=%d", v.DoublePrecisionFloatShaderOps)
    F11(D3D11_FEATURE_D3D10_X_HARDWARE_OPTIONS, D3D11_FEATURE_DATA_D3D10_X_HARDWARE_OPTIONS, "cs=%d", v.ComputeShaders_Plus_RawAndStructuredBuffers_Via_Shader_4_x)
    F11(D3D11_FEATURE_D3D11_OPTIONS, D3D11_FEATURE_DATA_D3D11_OPTIONS, "logicop=%d uavonly=%d discard=%d copyrange=%d cbpartial=%d cboffset=%d mapnoover=%d multisample_rtv_wh=%d sad=%d flagsclear=%d extresshare=%d",
        v.OutputMergerLogicOp, v.UAVOnlyRenderingForcedSampleCount, v.DiscardAPIsSeenByDriver, v.CopyWithOverlap, v.ConstantBufferPartialUpdate, v.ConstantBufferOffsetting,
        v.MapNoOverwriteOnDynamicConstantBuffer, v.MultisampleRTVWithForcedSampleCountOne, v.SAD4ShaderInstructions, v.FlagsForUpdateAndCopySeenByDriver, v.ExtendedResourceSharing)
    F11(D3D11_FEATURE_ARCHITECTURE_INFO, D3D11_FEATURE_DATA_ARCHITECTURE_INFO, "tbdr=%d", v.TileBasedDeferredRenderer)
    F11(D3D11_FEATURE_D3D9_OPTIONS, D3D11_FEATURE_DATA_D3D9_OPTIONS, "npot=%d", v.FullNonPow2TextureSupport)
    F11(D3D11_FEATURE_SHADER_MIN_PRECISION_SUPPORT, D3D11_FEATURE_DATA_SHADER_MIN_PRECISION_SUPPORT, "ps=%u other=%u", v.PixelShaderMinPrecision, v.AllOtherShaderStagesMinPrecision)
    F11(D3D11_FEATURE_D3D9_SHADOW_SUPPORT, D3D11_FEATURE_DATA_D3D9_SHADOW_SUPPORT, "shadow=%d", v.SupportsDepthAsTextureWithLessEqualComparisonFilter)
    F11(D3D11_FEATURE_D3D11_OPTIONS1, D3D11_FEATURE_DATA_D3D11_OPTIONS1, "tiled=%d minmax=%d clearview=%d mapdefault=%d", v.TiledResourcesTier, v.MinMaxFiltering, v.ClearViewAlsoSupportsDepthOnlyFormats, v.MapOnDefaultBuffers)
    F11(D3D11_FEATURE_D3D9_SIMPLE_INSTANCING_SUPPORT, D3D11_FEATURE_DATA_D3D9_SIMPLE_INSTANCING_SUPPORT, "inst=%d", v.SimpleInstancingSupported)
    F11(D3D11_FEATURE_MARKER_SUPPORT, D3D11_FEATURE_DATA_MARKER_SUPPORT, "profile=%d", v.Profile)
    F11(D3D11_FEATURE_D3D9_OPTIONS1, D3D11_FEATURE_DATA_D3D9_OPTIONS1, "npot=%d", v.FullNonPow2TextureSupported)
    F11(D3D11_FEATURE_D3D11_OPTIONS2, D3D11_FEATURE_DATA_D3D11_OPTIONS2, "psstencilref=%d typeduavload=%d rov=%d conservative=%d tiled=%d mapdeftex=%d swizzle=%d unified=%d",
        v.PSSpecifiedStencilRefSupported, v.TypedUAVLoadAdditionalFormats, v.ROVsSupported, v.ConservativeRasterizationTier, v.TiledResourcesTier, v.MapOnDefaultTextures, v.StandardSwizzle, v.UnifiedMemoryArchitecture)
    F11(D3D11_FEATURE_D3D11_OPTIONS3, D3D11_FEATURE_DATA_D3D11_OPTIONS3, "vprtfromany=%d", v.VPAndRTArrayIndexFromAnyShaderFeedingRasterizer)
    F11(D3D11_FEATURE_GPU_VIRTUAL_ADDRESS_SUPPORT, D3D11_FEATURE_DATA_GPU_VIRTUAL_ADDRESS_SUPPORT, "res=%u proc=%u", v.MaxGPUVirtualAddressBitsPerResource, v.MaxGPUVirtualAddressBitsPerProcess)
    F11(D3D11_FEATURE_D3D11_OPTIONS4, D3D11_FEATURE_DATA_D3D11_OPTIONS4, "nv12shared=%d", v.ExtendedNV12SharedTextureSupported)
    F11(D3D11_FEATURE_SHADER_CACHE, D3D11_FEATURE_DATA_SHADER_CACHE, "levels=%u", v.SupportFlags)
    F11(D3D11_FEATURE_D3D11_OPTIONS5, D3D11_FEATURE_DATA_D3D11_OPTIONS5, "sharedtier=%d", v.SharedResourceTier)
    for (int f = 1; f <= lastFormat; f++) {
        UINT s = 0; hr = dev->CheckFormatSupport((DXGI_FORMAT)f, &s);
        D3D11_FEATURE_DATA_FORMAT_SUPPORT2 s2 = { (DXGI_FORMAT)f, 0 }; dev->CheckFeatureSupport(D3D11_FEATURE_FORMAT_SUPPORT2, &s2, sizeof(s2));
        UINT q4 = 0, q8 = 0; dev->CheckMultisampleQualityLevels((DXGI_FORMAT)f, 4, &q4); dev->CheckMultisampleQualityLevels((DXGI_FORMAT)f, 8, &q8);
        P("d3d11.format%03d hr=%08lx support=%08x support2=%08x msaa4=%u msaa8=%u", f, hr, s, s2.OutFormatSupport2, q4, q8);
    }
    rel(ctx); rel(dev);
}

static void d3d12()
{
    ID3D12Device *dev = nullptr;
    static const struct { const char *n; D3D_FEATURE_LEVEL l; } lv[] = { {"12_2", (D3D_FEATURE_LEVEL)0xc200}, {"12_1", D3D_FEATURE_LEVEL_12_1}, {"12_0", D3D_FEATURE_LEVEL_12_0}, {"11_1", D3D_FEATURE_LEVEL_11_1}, {"11_0", D3D_FEATURE_LEVEL_11_0} };
    for (auto &l : lv) { HRESULT h = D3D12CreateDevice(nullptr, l.l, __uuidof(ID3D12Device), nullptr); P("d3d12.create.%s hr=%08lx", l.n, h); }
    HRESULT hr = D3D12CreateDevice(nullptr, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&dev));
    if (!dev) { P("d3d12.device none hr=%08lx", hr); return; }
    IUnknown *u = nullptr;
    static const struct { const char *n; GUID g; } di[] = {
        {"ID3D12Device1", __uuidof(ID3D12Device1)}, {"ID3D12Device2", __uuidof(ID3D12Device2)}, {"ID3D12Device3", __uuidof(ID3D12Device3)},
        {"ID3D12Device4", __uuidof(ID3D12Device4)}, {"ID3D12Device5", __uuidof(ID3D12Device5)}, {"ID3D12Device6", __uuidof(ID3D12Device6)},
        {"ID3D12Device7", __uuidof(ID3D12Device7)}, {"ID3D12Device8", __uuidof(ID3D12Device8)}, {"ID3D12Device9", __uuidof(ID3D12Device9)},
        {"ID3D12Device10", __uuidof(ID3D12Device10)}, {"ID3D12InfoQueue", __uuidof(ID3D12InfoQueue)}, {"ID3D12DeviceRemovedExtendedData", __uuidof(ID3D12DeviceRemovedExtendedData)} };
    for (auto &i : di) { hr = dev->QueryInterface(i.g, (void **)&u); P("d3d12.qi.%s %s", i.n, SUCCEEDED(hr) ? "yes" : "no"); rel(u); }
    ID3D12CommandAllocator *al = nullptr; dev->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, IID_PPV_ARGS(&al));
    ID3D12GraphicsCommandList *cl = nullptr; hr = al ? dev->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, al, nullptr, IID_PPV_ARGS(&cl)) : E_FAIL;
    P("d3d12.cmdlist hr=%08lx", hr);
    if (cl) {
        static const struct { const char *n; GUID g; } li[] = {
            {"ID3D12GraphicsCommandList1", __uuidof(ID3D12GraphicsCommandList1)}, {"ID3D12GraphicsCommandList2", __uuidof(ID3D12GraphicsCommandList2)},
            {"ID3D12GraphicsCommandList3", __uuidof(ID3D12GraphicsCommandList3)}, {"ID3D12GraphicsCommandList4", __uuidof(ID3D12GraphicsCommandList4)},
            {"ID3D12GraphicsCommandList5", __uuidof(ID3D12GraphicsCommandList5)}, {"ID3D12GraphicsCommandList6", __uuidof(ID3D12GraphicsCommandList6)},
            {"ID3D12GraphicsCommandList7", __uuidof(ID3D12GraphicsCommandList7)} };
        for (auto &i : li) { hr = cl->QueryInterface(i.g, (void **)&u); P("d3d12.qi.%s %s", i.n, SUCCEEDED(hr) ? "yes" : "no"); rel(u); }
    }
    rel(cl); rel(al);
    static const D3D12_COMMAND_LIST_TYPE qt[] = { D3D12_COMMAND_LIST_TYPE_DIRECT, D3D12_COMMAND_LIST_TYPE_COMPUTE, D3D12_COMMAND_LIST_TYPE_COPY };
    for (auto t : qt) { D3D12_COMMAND_QUEUE_DESC qd = {}; qd.Type = t; ID3D12CommandQueue *q = nullptr; hr = dev->CreateCommandQueue(&qd, IID_PPV_ARGS(&q));
        UINT64 freq = 0; HRESULT h2 = q ? q->GetTimestampFrequency(&freq) : E_FAIL; P("d3d12.queue%d hr=%08lx timestamp_hr=%08lx has_freq=%d", t, hr, h2, freq != 0); rel(q); }
#define F12(id, type, init, fmt, ...) { type v = init; hr = dev->CheckFeatureSupport(id, &v, sizeof(v)); P("d3d12." #id " hr=%08lx " fmt, hr, __VA_ARGS__); }
    F12(D3D12_FEATURE_D3D12_OPTIONS, D3D12_FEATURE_DATA_D3D12_OPTIONS, {}, "doubles=%d logicop=%d minprec=%d tiled=%d binding=%d psstencilref=%d typeduav=%d rov=%d conservative=%d maxva=%u swizzle=%d xnode=%d xadapterrow=%d vprt=%d heaptier=%d",
        v.DoublePrecisionFloatShaderOps, v.OutputMergerLogicOp, v.MinPrecisionSupport, v.TiledResourcesTier, v.ResourceBindingTier, v.PSSpecifiedStencilRefSupported, v.TypedUAVLoadAdditionalFormats,
        v.ROVsSupported, v.ConservativeRasterizationTier, v.MaxGPUVirtualAddressBitsPerResource, v.StandardSwizzle64KBSupported, v.CrossNodeSharingTier, v.CrossAdapterRowMajorTextureSupported,
        v.VPAndRTArrayIndexFromAnyShaderFeedingRasterizerSupportedWithoutGSEmulation, v.ResourceHeapTier)
    F12(D3D12_FEATURE_ARCHITECTURE, D3D12_FEATURE_DATA_ARCHITECTURE, {}, "tbr=%d uma=%d cacheuma=%d", v.TileBasedRenderer, v.UMA, v.CacheCoherentUMA)
    F12(D3D12_FEATURE_ARCHITECTURE1, D3D12_FEATURE_DATA_ARCHITECTURE1, {}, "tbr=%d uma=%d cacheuma=%d isolatedmmu=%d", v.TileBasedRenderer, v.UMA, v.CacheCoherentUMA, v.IsolatedMMU)
    F12(D3D12_FEATURE_GPU_VIRTUAL_ADDRESS_SUPPORT, D3D12_FEATURE_DATA_GPU_VIRTUAL_ADDRESS_SUPPORT, {}, "res=%u proc=%u", v.MaxGPUVirtualAddressBitsPerResource, v.MaxGPUVirtualAddressBitsPerProcess)
    static const D3D_FEATURE_LEVEL all[] = { D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_12_0, D3D_FEATURE_LEVEL_12_1, (D3D_FEATURE_LEVEL)0xc200 };
    { D3D12_FEATURE_DATA_FEATURE_LEVELS v = { 5, all, (D3D_FEATURE_LEVEL)0 }; hr = dev->CheckFeatureSupport(D3D12_FEATURE_FEATURE_LEVELS, &v, sizeof(v)); P("d3d12.D3D12_FEATURE_FEATURE_LEVELS hr=%08lx max=%04x", hr, v.MaxSupportedFeatureLevel); }
    for (int m = 0x69; m >= 0x60; m--) { D3D12_FEATURE_DATA_SHADER_MODEL v = { (D3D_SHADER_MODEL)m }; hr = dev->CheckFeatureSupport(D3D12_FEATURE_SHADER_MODEL, &v, sizeof(v)); P("d3d12.shadermodel.ask%02x hr=%08lx got=%02x", m, hr, v.HighestShaderModel); }
    F12(D3D12_FEATURE_D3D12_OPTIONS1, D3D12_FEATURE_DATA_D3D12_OPTIONS1, {}, "waveops=%d lanemin=%u lanemax=%u totallanes_any=%d expandcompute=%d int64=%d", v.WaveOps, v.WaveLaneCountMin, v.WaveLaneCountMax, v.TotalLaneCount > 0, v.ExpandedComputeResourceStates, v.Int64ShaderOps)
    F12(D3D12_FEATURE_PROTECTED_RESOURCE_SESSION_SUPPORT, D3D12_FEATURE_DATA_PROTECTED_RESOURCE_SESSION_SUPPORT, {}, "flags=%u", v.Support)
    for (int rv = 1; rv <= 3; rv++) { D3D12_FEATURE_DATA_ROOT_SIGNATURE v = { (D3D_ROOT_SIGNATURE_VERSION)rv }; hr = dev->CheckFeatureSupport(D3D12_FEATURE_ROOT_SIGNATURE, &v, sizeof(v)); P("d3d12.rootsig.ask%d hr=%08lx got=%d", rv, hr, v.HighestVersion); }
    F12(D3D12_FEATURE_D3D12_OPTIONS2, D3D12_FEATURE_DATA_D3D12_OPTIONS2, {}, "depthboundstest=%d programmablesamples=%d", v.DepthBoundsTestSupported, v.ProgrammableSamplePositionsTier)
    F12(D3D12_FEATURE_SHADER_CACHE, D3D12_FEATURE_DATA_SHADER_CACHE, {}, "flags=%u", v.SupportFlags)
    for (auto t : qt) { D3D12_FEATURE_DATA_COMMAND_QUEUE_PRIORITY v = { t, 100, FALSE }; hr = dev->CheckFeatureSupport(D3D12_FEATURE_COMMAND_QUEUE_PRIORITY, &v, sizeof(v)); P("d3d12.queuepriority%d hr=%08lx high=%d", t, hr, v.PriorityForTypeIsSupported); }
    F12(D3D12_FEATURE_D3D12_OPTIONS3, D3D12_FEATURE_DATA_D3D12_OPTIONS3, {}, "copyqueuetimestamps=%d castfmt=%d writebuffer=%u viewinst=%d barycentrics=%d", v.CopyQueueTimestampQueriesSupported, v.CastingFullyTypedFormatSupported, v.WriteBufferImmediateSupportFlags, v.ViewInstancingTier, v.BarycentricsSupported)
    F12(D3D12_FEATURE_EXISTING_HEAPS, D3D12_FEATURE_DATA_EXISTING_HEAPS, {}, "supported=%d", v.Supported)
    F12(D3D12_FEATURE_D3D12_OPTIONS4, D3D12_FEATURE_DATA_D3D12_OPTIONS4, {}, "msaa64k=%d sharedtier=%d native16=%d", v.MSAA64KBAlignedTextureSupported, v.SharedResourceCompatibilityTier, v.Native16BitShaderOpsSupported)
    F12(D3D12_FEATURE_SERIALIZATION, D3D12_FEATURE_DATA_SERIALIZATION, {}, "heaptier=%d", v.HeapSerializationTier)
    F12(D3D12_FEATURE_CROSS_NODE, D3D12_FEATURE_DATA_CROSS_NODE, {}, "tier=%d atomic=%d", v.SharingTier, v.AtomicShaderInstructions)
    F12(D3D12_FEATURE_D3D12_OPTIONS5, D3D12_FEATURE_DATA_D3D12_OPTIONS5, {}, "srvonlytiled3=%d renderpasses=%d raytracing=%d", v.SRVOnlyTiledResourceTier3, v.RenderPassesTier, v.RaytracingTier)
    F12(D3D12_FEATURE_D3D12_OPTIONS6, D3D12_FEATURE_DATA_D3D12_OPTIONS6, {}, "addshadingrates=%d perprimvp=%d vrs=%d tile=%u bgproc=%d", v.AdditionalShadingRatesSupported, v.PerPrimitiveShadingRateSupportedWithViewportIndexing, v.VariableShadingRateTier, v.ShadingRateImageTileSize, v.BackgroundProcessingSupported)
    F12(D3D12_FEATURE_D3D12_OPTIONS7, D3D12_FEATURE_DATA_D3D12_OPTIONS7, {}, "mesh=%d samplerfeedback=%d", v.MeshShaderTier, v.SamplerFeedbackTier)
    F12(D3D12_FEATURE_D3D12_OPTIONS8, D3D12_FEATURE_DATA_D3D12_OPTIONS8, {}, "unalignedbc=%d", v.UnalignedBlockTexturesSupported)
    F12(D3D12_FEATURE_D3D12_OPTIONS9, D3D12_FEATURE_DATA_D3D12_OPTIONS9, {}, "meshstats=%d meshfullrt=%d typed64atomics=%d derivs=%d group64atomics=%d wavemma=%d", v.MeshShaderPipelineStatsSupported, v.MeshShaderSupportsFullRangeRenderTargetArrayIndex,
        v.AtomicInt64OnTypedResourceSupported, v.DerivativesInMeshAndAmplificationShadersSupported, v.AtomicInt64OnGroupSharedSupported, v.WaveMMATier)
    F12(D3D12_FEATURE_D3D12_OPTIONS10, D3D12_FEATURE_DATA_D3D12_OPTIONS10, {}, "vrssumcombiner=%d meshperprimvrs=%d", v.VariableRateShadingSumCombinerSupported, v.MeshShaderPerPrimitiveShadingRateSupported)
    F12(D3D12_FEATURE_D3D12_OPTIONS11, D3D12_FEATURE_DATA_D3D12_OPTIONS11, {}, "heap64atomics=%d", v.AtomicInt64OnDescriptorHeapResourceSupported)
    F12(D3D12_FEATURE_D3D12_OPTIONS12, D3D12_FEATURE_DATA_D3D12_OPTIONS12, {}, "msprimvrs=%d enhancedbarriers=%d relaxedcasting=%d", v.MSPrimitivesPipelineStatisticIncludesCulledPrimitives, v.EnhancedBarriersSupported, v.RelaxedFormatCastingSupported)
    F12(D3D12_FEATURE_D3D12_OPTIONS13, D3D12_FEATURE_DATA_D3D12_OPTIONS13, {}, "unrestrictedpitch=%d unrestrictedva=%d invertedvp_y=%d invertedvp_h=%d texcopy3d=%d alphablend=%d", v.UnrestrictedBufferTextureCopyPitchSupported, v.UnrestrictedVertexElementAlignmentSupported, v.InvertedViewportHeightFlipsYSupported, v.InvertedViewportDepthFlipsZSupported, v.TextureCopyBetweenDimensionsSupported, v.AlphaBlendFactorSupported)
    for (int f = 1; f <= lastFormat; f++) {
        D3D12_FEATURE_DATA_FORMAT_SUPPORT v = { (DXGI_FORMAT)f, D3D12_FORMAT_SUPPORT1_NONE, D3D12_FORMAT_SUPPORT2_NONE }; hr = dev->CheckFeatureSupport(D3D12_FEATURE_FORMAT_SUPPORT, &v, sizeof(v));
        D3D12_FEATURE_DATA_MULTISAMPLE_QUALITY_LEVELS m4 = { (DXGI_FORMAT)f, 4, D3D12_MULTISAMPLE_QUALITY_LEVELS_FLAG_NONE, 0 }, m8 = { (DXGI_FORMAT)f, 8, D3D12_MULTISAMPLE_QUALITY_LEVELS_FLAG_NONE, 0 };
        dev->CheckFeatureSupport(D3D12_FEATURE_MULTISAMPLE_QUALITY_LEVELS, &m4, sizeof(m4)); dev->CheckFeatureSupport(D3D12_FEATURE_MULTISAMPLE_QUALITY_LEVELS, &m8, sizeof(m8));
        D3D12_FEATURE_DATA_FORMAT_INFO fi = { (DXGI_FORMAT)f, 0 }; HRESULT h3 = dev->CheckFeatureSupport(D3D12_FEATURE_FORMAT_INFO, &fi, sizeof(fi));
        P("d3d12.format%03d hr=%08lx support1=%08x support2=%08x msaa4=%u msaa8=%u planes_hr=%08lx planes=%u", f, hr, v.Support1, v.Support2, m4.NumQualityLevels, m8.NumQualityLevels, h3, fi.PlaneCount);
    }
    rel(dev);
}

int main()
{
    setvbuf(stdout, nullptr, _IONBF, 0);
    dxgi(); d3d11(); d3d12();
    P("RESULT: done");
    return 0;
}
