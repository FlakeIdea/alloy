// Asks Windows for the East Asian fonts games and store apps name, and checks each one comes back with real
// glyphs for its language (not empty boxes). Alloy points these names at fonts that come with macOS.
#include <windows.h>
#include <stdio.h>

struct probe { const wchar_t *face; const char *name; wchar_t sample; };

static int check(const struct probe *p)
{
    HDC dc = CreateCompatibleDC(NULL);
    HFONT font = CreateFontW(24, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, 0, 0, p->face);
    HGDIOBJ old = SelectObject(dc, font);
    wchar_t got[LF_FACESIZE] = {0};
    WORD glyph = 0xffff;
    GetTextFaceW(dc, LF_FACESIZE, got);
    DWORD n = GetGlyphIndicesW(dc, &p->sample, 1, &glyph, GGI_MARK_NONEXISTING_GLYPHS);
    int ok = n == 1 && glyph != 0xffff;
    printf("%-22s face=\"%ls\" glyph=%u %s\n", p->name, got, glyph, ok ? "ok" : "MISSING");
    SelectObject(dc, old);
    DeleteObject(font);
    DeleteDC(dc);
    return ok;
}

int main(void)
{
    static const struct probe probes[] = {
        { L"MS Gothic", "MS Gothic", 0x3042 },
        { L"MS UI Gothic", "MS UI Gothic", 0x3042 },
        { L"Meiryo", "Meiryo", 0x3042 },
        { L"MS Mincho", "MS Mincho", 0x3042 },
        { L"SimSun", "SimSun", 0x4f60 },
        { L"Microsoft YaHei", "Microsoft YaHei", 0x4f60 },
        { L"MingLiU", "MingLiU", 0x4f60 },
        { L"Microsoft JhengHei", "Microsoft JhengHei", 0x4f60 },
        { L"Gulim", "Gulim", 0xd55c },
        { L"Malgun Gothic", "Malgun Gothic", 0xd55c },
    };
    int good = 0, total = sizeof(probes) / sizeof(probes[0]);
    for (int i = 0; i < total; i++) good += check(&probes[i]);
    printf("%d of %d\nRESULT: %s\n", good, total, good == total ? "PASS" : "FAIL");
    return good == total ? 0 : 1;
}
