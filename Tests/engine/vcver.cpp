// Which Visual C++ runtime a game gets (Alloy fix 94, VOIN's "Microsoft Visual C++ ... is required").
// Newer Unreal Engine 5 starters read the version of msvcp140_2.dll and vcruntime140_1.dll as loaded, and refuse
// Wine's own copies (14.42). When Microsoft's runtime is in the environment, Alloy must make Wine load it.
// Writes C:\vcver.log: each DLL's path, version, and whether it is Wine's own ("Wine builtin DLL" in its header).
// Build: x86_64-w64-mingw32-g++ -O1 -static -o vcver.exe vcver.cpp -lversion
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <vector>

static bool report(FILE *f, const char *name) {
  HMODULE m = LoadLibraryA(name);
  if (!m) {
    fprintf(f, "%s: not loaded (error %lu)\n", name, GetLastError());
    return false;
  }
  char path[MAX_PATH] = {};
  GetModuleFileNameA(m, path, MAX_PATH);
  bool wine = !memcmp((const char *)m + 0x40, "Wine builtin DLL", 16);
  unsigned a = 0, b = 0, c = 0, d = 0;
  DWORD handle = 0, size = GetFileVersionInfoSizeA(path, &handle);
  std::vector<char> data(size ? size : 1);
  VS_FIXEDFILEINFO *v = nullptr;
  UINT length = 0;
  if (size && GetFileVersionInfoA(path, 0, size, data.data()) && VerQueryValueA(data.data(), "\\", (void **)&v, &length)) {
    a = HIWORD(v->dwFileVersionMS), b = LOWORD(v->dwFileVersionMS), c = HIWORD(v->dwFileVersionLS), d = LOWORD(v->dwFileVersionLS);
  }
  fprintf(f, "%s: %s, version %u.%u.%u.%u, %s\n", name, path, a, b, c, d, wine ? "Wine's own" : "Microsoft's");
  return !wine;
}

int main() {
  FILE *f = fopen("C:\\vcver.log", "w");
  if (!f)
    return 1;
  bool microsoft = true;
  for (const char *name : {"msvcp140.dll", "msvcp140_2.dll", "vcruntime140.dll", "vcruntime140_1.dll"})
    microsoft &= report(f, name);
  fprintf(f, "RESULT: %s\n", microsoft ? "PASS (Microsoft's runtime)" : "FAIL (Wine's own runtime)");
  fclose(f);
  Sleep(3000);
  return 0;
}
