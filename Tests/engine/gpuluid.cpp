// The graphics card's id (LUID) must be the same wherever a game reads it: from DXGI, from Direct3D 12, and from
// Windows' device list (setupapi). Diablo IV compares them and stops when they differ. Also prints what Windows says
// about hardware GPU scheduling (frame generation asks for it).
// The 32-bit build (gpuluid32) checks DXGI against the device list only: the engine's Direct3D 12 is 64-bit only. Before
// 21 Dec 2026 the 32-bit dxgi.dll still made its id from Metal's registry id and failed.
#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <dxgi1_6.h>
#include <setupapi.h>
#include <devguid.h>
#include <devpropdef.h>
#include <stdio.h>

DEFINE_DEVPROPKEY(KEY_GPU_LUID, 0x60b193cb, 0x5276, 0x4d0f, 0x96, 0xfc, 0xf1, 0x73, 0xab, 0xad, 0x3e, 0xc6, 2);

typedef struct { UINT hAdapter; UINT Type; void *pPrivateDriverData; UINT PrivateDriverDataSize; } KMT_QUERYADAPTERINFO;
typedef struct { LUID AdapterLuid; UINT hAdapter; } KMT_OPENADAPTERFROMLUID;
typedef struct { UINT hAdapter; } KMT_CLOSEADAPTER;
typedef NTSTATUS (WINAPI *KmtQuery)(KMT_QUERYADAPTERINFO *);
typedef NTSTATUS (WINAPI *KmtOpen)(KMT_OPENADAPTERFROMLUID *);
typedef NTSTATUS (WINAPI *KmtClose)(KMT_CLOSEADAPTER *);

int main()
{
    setvbuf(stdout, nullptr, _IONBF, 0);
    LUID dxgi = {}, d3d12 = {}, setup = {};
    bool haveDxgi = false, have12 = false, haveSetup = false;
    IDXGIFactory1 *f = nullptr; IDXGIAdapter1 *a = nullptr;
    if (SUCCEEDED(CreateDXGIFactory1(IID_PPV_ARGS(&f))) && SUCCEEDED(f->EnumAdapters1(0, &a))) {
        DXGI_ADAPTER_DESC1 d; a->GetDesc1(&d); dxgi = d.AdapterLuid; haveDxgi = true;
    }
    printf("dxgi luid %08lx:%08lx\n", dxgi.HighPart, dxgi.LowPart);
#ifdef _WIN64
    ID3D12Device *dev = nullptr;
    if (SUCCEEDED(D3D12CreateDevice(nullptr, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&dev)))) { d3d12 = dev->GetAdapterLuid(); have12 = true; }
#endif
    printf("d3d12 luid %08lx:%08lx\n", d3d12.HighPart, d3d12.LowPart);
    HDEVINFO set = SetupDiGetClassDevsW(&GUID_DEVCLASS_DISPLAY, nullptr, nullptr, DIGCF_PRESENT);
    if (set != INVALID_HANDLE_VALUE) {
        SP_DEVINFO_DATA dd = { sizeof(dd) };
        for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dd); i++) {
            DEVPROPTYPE type = 0; LUID l = {};
            BOOL ok = SetupDiGetDevicePropertyW(set, &dd, &KEY_GPU_LUID, &type, (BYTE *)&l, sizeof(l), nullptr, 0);
            printf("setupapi display device %lu luid %s %08lx:%08lx\n", i, ok ? "ok" : "none", l.HighPart, l.LowPart);
            if (ok && !haveSetup) { setup = l; haveSetup = true; }
        }
        SetupDiDestroyDeviceInfoList(set);
    }
    if (haveDxgi) {
        KMT_OPENADAPTERFROMLUID open = { dxgi, 0 };
        HMODULE gdi = LoadLibraryW(L"gdi32.dll");
        KmtOpen D3DKMTOpenAdapterFromLuid = (KmtOpen)(void *)GetProcAddress(gdi, "D3DKMTOpenAdapterFromLuid");
        KmtQuery D3DKMTQueryAdapterInfo = (KmtQuery)(void *)GetProcAddress(gdi, "D3DKMTQueryAdapterInfo");
        KmtClose D3DKMTCloseAdapter = (KmtClose)(void *)GetProcAddress(gdi, "D3DKMTCloseAdapter");
        NTSTATUS st = D3DKMTOpenAdapterFromLuid(&open);
        printf("D3DKMTOpenAdapterFromLuid(dxgi luid) status %08lx\n", st);
        if (!st) {
            UINT caps = 0; KMT_QUERYADAPTERINFO q = { open.hAdapter, 70 /* KMTQAITYPE_WDDM_2_7_CAPS */, &caps, sizeof(caps) };
            st = D3DKMTQueryAdapterInfo(&q);
            printf("hardware GPU scheduling: status %08lx supported=%u enabled=%u\n", st, caps & 1, (caps >> 1) & 1);
            KMT_CLOSEADAPTER c = { open.hAdapter }; D3DKMTCloseAdapter(&c);
        }
    }
    bool same = haveDxgi && haveSetup && !memcmp(&dxgi, &setup, sizeof(LUID)) && (!have12 || !memcmp(&dxgi, &d3d12, sizeof(LUID)));
    printf("RESULT: %s\n", same ? "PASS" : "FAIL");
    return same ? 0 : 1;
}
