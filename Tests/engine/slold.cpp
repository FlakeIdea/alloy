// Alloy engine test: NVIDIA Streamline 1.x settings handed to the engine's Streamline stand-in (GitHub issue 6,
// Returnal: "Fatal error!" 1.5 s after start, an access violation reading 0x7 inside d3d12.dll's slInit). Streamline
// 1.x's Preferences has no header (next, struct type, version), so the stand-in read its fields at the wrong places
// and took a small number for the engine version text. Two calls:
//   old:  a Streamline 1.x Preferences (show console, log level, plugin paths, log folder, three callbacks, flags,
//         features, application id, engine, engine version...) with the fields Returnal has: must return an error
//         (30, unsupported interface) and not crash
//   new:  a Streamline 2 Preferences with its header (version 1): must return 0
// Before the fix (engine 3.0.2) the program ends inside slInit on the first call. Prints "RESULT: PASS" or
// "RESULT: FAIL".
//
//   x86_64-w64-mingw32-g++ -O1 -static -o slold.exe slold.cpp
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>

typedef int32_t(__cdecl *InitFn)(const void *, uint64_t);

// Streamline 1.x's layout (no header).
struct OldPreferences {
  bool show_console;
  uint32_t log_level;
  const wchar_t **paths_to_plugins;
  uint32_t num_paths_to_plugins;
  const wchar_t *path_to_logs_and_data;
  void *allocate_callback, *release_callback, *log_message_callback;
  uint64_t flags;
  const uint32_t *features_to_load;
  uint32_t num_features_to_load;
  uint32_t application_id;
  uint32_t engine;
  const char *engine_version;
  const char *project_id;
};

// Streamline 2's layout (as the engine's sl_layout.h).
struct NewPreferences {
  void *next;
  uint8_t type[16];
  size_t version;
  bool show_console;
  uint32_t log_level;
  const wchar_t **paths_to_plugins;
  uint32_t num_paths_to_plugins;
  const wchar_t *path_to_logs_and_data;
  void *allocate_callback, *release_callback, *log_message_callback;
  uint64_t flags;
  const uint32_t *features_to_load;
  uint32_t num_features_to_load;
  uint32_t application_id;
  uint32_t engine;
  const char *engine_version;
  const char *project_id;
  uint32_t render_api;
};

static LONG WINAPI crashed(EXCEPTION_POINTERS *e) {
  printf("  crashed: exception 0x%08lx\nRESULT: FAIL\n", e->ExceptionRecord->ExceptionCode);
  fflush(stdout);
  ExitProcess(1);
  return EXCEPTION_EXECUTE_HANDLER;
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  SetUnhandledExceptionFilter(crashed);
  HMODULE d3d12 = LoadLibraryA("d3d12.dll");
  auto init = d3d12 ? (InitFn)GetProcAddress(d3d12, "slInit") : nullptr;
  if (!init) {
    printf("FAILED: this d3d12.dll has no slInit (not Alloy's engine)\nRESULT: FAIL\n");
    return 1;
  }
  static const wchar_t *paths[] = {L"C:\\game\\plugins"};
  static const uint32_t features[] = {1000}; // DLSS Frame Generation in Streamline 1.x's numbering
  int failures = 0;

  OldPreferences old_prefs = {};
  old_prefs.log_level = 1;
  old_prefs.paths_to_plugins = paths;
  old_prefs.num_paths_to_plugins = 1;
  old_prefs.path_to_logs_and_data = L"C:\\game\\logs";
  old_prefs.flags = 7;
  old_prefs.features_to_load = features;
  old_prefs.num_features_to_load = 1;
  old_prefs.application_id = 7;
  old_prefs.engine = 1;
  old_prefs.engine_version = "4.27";
  int32_t r = init(&old_prefs, 7);
  printf("  Streamline 1.x settings: slInit returned %d (want an error, not 0)\n", r);
  if (r == 0)
    failures++;

  NewPreferences new_prefs = {};
  new_prefs.version = 1;
  new_prefs.log_level = 1;
  new_prefs.engine = 1;
  new_prefs.engine_version = "5.3";
  new_prefs.render_api = 1;
  r = init(&new_prefs, (uint64_t(2) << 48) | (uint64_t(7) << 32));
  printf("  Streamline 2 settings:   slInit returned %d (want 0)\n", r);
  if (r != 0)
    failures++;

  printf(failures ? "RESULT: FAIL\n" : "RESULT: PASS\n");
  return failures ? 1 : 0;
}
