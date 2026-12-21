// What a game's own font code finds in C:\Windows\Fonts. Unity reads every .ttf/.ttc/.otf file there to find a font
// by its family name (its default font, Arial, included); other engines open C:\Windows\Fonts\arial.ttf by name.
// Also counts Windows' own font lists (GDI and DirectWrite), which should not change when the folder fills.
//
// Build: x86_64-w64-mingw32-g++ -O1 -static -municode fontfolder.cpp -o fontfolder.exe -lgdi32 -ldwrite
// Prints "RESULT: PASS" when the folder scan finds Arial, Times New Roman and Courier New and arial.ttf opens.
#include <windows.h>
#include <dwrite.h>
#include <stdio.h>
#include <set>
#include <string>
#include <vector>

static unsigned be16(const unsigned char *p) { return (p[0] << 8) | p[1]; }
static unsigned be32(const unsigned char *p) { return ((unsigned)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

// The family name (name ID 1) of the first font in a .ttf/.otf/.ttc file, as Unity's scan would read it.
static std::wstring family_name(const std::vector<unsigned char> &f)
{
    size_t base = 0;
    if (f.size() < 12) return L"";
    if (!memcmp(f.data(), "ttcf", 4))
    {
        if (f.size() < 16) return L"";
        base = be32(&f[12]);
    }
    if (base + 12 > f.size()) return L"";
    unsigned tables = be16(&f[base + 4]);
    for (unsigned i = 0; i < tables; i++)
    {
        size_t rec = base + 12 + i * 16;
        if (rec + 16 > f.size()) return L"";
        if (memcmp(&f[rec], "name", 4)) continue;
        size_t name = be32(&f[rec + 8]);
        if (name + 6 > f.size()) return L"";
        unsigned count = be16(&f[name + 2]), strings = name + be16(&f[name + 4]);
        std::wstring mac;
        for (unsigned j = 0; j < count; j++)
        {
            size_t r = name + 6 + j * 12;
            if (r + 12 > f.size()) break;
            unsigned platform = be16(&f[r]), id = be16(&f[r + 6]), len = be16(&f[r + 8]), off = be16(&f[r + 10]);
            if (id != 1 || strings + off + len > f.size()) continue;
            const unsigned char *s = &f[strings + off];
            if (platform == 3 || platform == 0)
            {
                std::wstring w;
                for (unsigned k = 0; k + 1 < len; k += 2) w += (wchar_t)be16(s + k);
                return w;
            }
            if (platform == 1 && mac.empty())
                for (unsigned k = 0; k < len; k++) mac += (wchar_t)s[k];
        }
        return mac;
    }
    return L"";
}

static int CALLBACK count_family(const LOGFONTW *lf, const TEXTMETRICW *, DWORD, LPARAM param)
{
    ((std::set<std::wstring> *)param)->insert(lf->lfFaceName);
    return 1;
}

static int CALLBACK count_face(const LOGFONTW *, const TEXTMETRICW *, DWORD, LPARAM param)
{
    ++*(int *)param;
    return 1;
}

int wmain(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    wchar_t windows[MAX_PATH], pattern[MAX_PATH + 16];
    GetWindowsDirectoryW(windows, MAX_PATH);
    swprintf(pattern, MAX_PATH + 16, L"%ls\\Fonts\\*", windows);

    // 1. The folder, read the way Unity reads it.
    int files = 0, links_ok = 0;
    std::set<std::wstring> families;
    WIN32_FIND_DATAW fd;
    HANDLE find = FindFirstFileW(pattern, &fd);
    if (find != INVALID_HANDLE_VALUE)
    {
        do
        {
            const wchar_t *dot = wcsrchr(fd.cFileName, L'.');
            if (!dot || (_wcsicmp(dot, L".ttf") && _wcsicmp(dot, L".ttc") && _wcsicmp(dot, L".otf"))) continue;
            files++;
            wchar_t path[MAX_PATH * 2];
            swprintf(path, MAX_PATH * 2, L"%ls\\Fonts\\%ls", windows, fd.cFileName);
            HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
            if (h == INVALID_HANDLE_VALUE) continue;
            DWORD size = GetFileSize(h, NULL), got = 0;
            std::vector<unsigned char> data(size);
            if (size && ReadFile(h, data.data(), size, &got, NULL) && got == size)
            {
                std::wstring fam = family_name(data);
                if (!fam.empty()) { families.insert(fam); links_ok++; }
            }
            CloseHandle(h);
        } while (FindNextFileW(find, &fd));
        FindClose(find);
    }
    printf("C:\\Windows\\Fonts: %d font files, %d readable, %zu families\n", files, links_ok, families.size());
    int found = 0;
    for (const wchar_t *want : {L"Arial", L"Times New Roman", L"Courier New", L"Verdana", L"Arial Unicode MS"})
    {
        bool has = families.count(want) > 0;
        if (has && (!wcscmp(want, L"Arial") || !wcscmp(want, L"Times New Roman") || !wcscmp(want, L"Courier New"))) found++;
        printf("  %ls: %s\n", want, has ? "found" : "MISSING");
    }
    swprintf(pattern, MAX_PATH + 16, L"%ls\\Fonts\\arial.ttf", windows);
    HANDLE arial = CreateFileW(pattern, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    printf("open C:\\Windows\\Fonts\\arial.ttf by name: %s\n", arial != INVALID_HANDLE_VALUE ? "yes" : "NO");
    if (arial != INVALID_HANDLE_VALUE) CloseHandle(arial);

    // 2. Windows' own font lists, for comparing before and after.
    HDC dc = GetDC(NULL);
    LOGFONTW lf = {};
    lf.lfCharSet = DEFAULT_CHARSET;
    std::set<std::wstring> gdi;
    EnumFontFamiliesExW(dc, &lf, (FONTENUMPROCW)count_family, (LPARAM)&gdi, 0);
    int arial_faces = 0;
    wcscpy(lf.lfFaceName, L"Arial");
    EnumFontFamiliesExW(dc, &lf, (FONTENUMPROCW)count_face, (LPARAM)&arial_faces, 0);
    HFONT tahoma = CreateFontW(-16, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, 0, 0, L"Tahoma");
    HGDIOBJ old = SelectObject(dc, tahoma);
    DWORD tahoma_size = GetFontData(dc, 0, 0, NULL, 0);
    SelectObject(dc, old);
    DeleteObject(tahoma);
    ReleaseDC(NULL, dc);
    printf("GDI: %zu families, %d Arial entries, Tahoma file %lu bytes\n", gdi.size(), arial_faces, tahoma_size);

    IDWriteFactory *factory = NULL;
    IDWriteFontCollection *collection = NULL;
    if (SUCCEEDED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), (IUnknown **)&factory))
            && SUCCEEDED(factory->GetSystemFontCollection(&collection, FALSE)))
    {
        UINT32 index = 0, faces = 0;
        BOOL exists = FALSE;
        IDWriteFontFamily *family = NULL;
        if (SUCCEEDED(collection->FindFamilyName(L"Arial", &index, &exists)) && exists
                && SUCCEEDED(collection->GetFontFamily(index, &family)))
        {
            faces = family->GetFontCount();
            family->Release();
        }
        printf("DirectWrite: %u families, Arial has %u faces\n", collection->GetFontFamilyCount(), faces);
        collection->Release();
    }
    if (factory) factory->Release();

    bool ok = found == 3 && arial != INVALID_HANDLE_VALUE;
    printf("RESULT: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
