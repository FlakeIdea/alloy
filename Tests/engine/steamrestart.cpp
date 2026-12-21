// Stand-in for Steam restarting itself ("Steam would not start").
// On its first start Steam updates itself, starts its new copy and exits with code 42. Alloy took that for Steam closing:
// the run ended while the new Steam was still opening. Name this steam.exe and add it to the library as a program:
//   first start: writes restarted.flag next to itself, starts a second copy, exits with 42;
//   second copy: stays 20 s (as Steam would until it's closed), removes the flag, exits with 0.
// Alloy should show it running until the second copy ends ("Steam restarted itself … follows the new copy").
// Writes what it did to C:\steamrestart.log.
// Build: x86_64-w64-mingw32-g++ -O1 -static -o steam.exe steamrestart.cpp
#include <windows.h>
#include <cstdio>

static void say(const char *what) {
  FILE *log = fopen("C:\\steamrestart.log", "a");
  if (!log)
    return;
  SYSTEMTIME now;
  GetLocalTime(&now);
  fprintf(log, "%02d:%02d:%02d pid %lu: %s\n", now.wHour, now.wMinute, now.wSecond, GetCurrentProcessId(), what);
  fclose(log);
}

int main() {
  char self[MAX_PATH], flag[MAX_PATH];
  GetModuleFileNameA(nullptr, self, MAX_PATH);
  lstrcpyA(flag, self);
  char *slash = strrchr(flag, '\\');
  lstrcpyA(slash ? slash + 1 : flag, "restarted.flag");

  if (GetFileAttributesA(flag) == INVALID_FILE_ATTRIBUTES) {
    HANDLE f = CreateFileA(flag, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (f != INVALID_HANDLE_VALUE)
      CloseHandle(f);
    STARTUPINFOA si = {sizeof(si)};
    PROCESS_INFORMATION pi = {};
    char line[MAX_PATH + 4];
    wsprintfA(line, "\"%s\"", self);
    if (!CreateProcessA(self, line, nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
      say("first copy: could not start the second copy");
      DeleteFileA(flag);
      return 1;
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    say("first copy: started the new copy, exiting with 42 (as Steam after its update)");
    Sleep(500);
    ExitProcess(42);
  }
  say("second copy: running for 20 s");
  Sleep(20000);
  DeleteFileA(flag);
  say("second copy: exiting with 0");
  return 0;
}
