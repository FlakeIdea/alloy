// Alloy engine test: a program opens the microphone while macOS's question about it is still unanswered (Wine patch
// 0032). It must not wait for the answer: the format check returns at once and opening the recording stream gives up
// after about 5 seconds with E_ACCESSDENIED. Nothing is recorded (the stream is never started). Writes what it saw to
// C:\micwait.log and prints it.
//
//   x86_64-w64-mingw32-g++ -O1 -static -o micwait.exe micwait.cpp -lole32
//
// Start it the way Alloy starts a game, so macOS counts it as Alloy's (a program started from a terminal is asked
// about as the terminal's).
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <cstdio>
#include <cstdarg>

static FILE *logf;
static void say(const char *fmt, ...) {
  char buf[512];
  va_list a;
  va_start(a, fmt);
  vsnprintf(buf, sizeof buf, fmt, a);
  va_end(a);
  printf("%s\n", buf);
  if (logf) {
    fprintf(logf, "%s\n", buf);
    fflush(logf);
  }
}

int main() {
  setvbuf(stdout, nullptr, _IONBF, 0);
  logf = fopen("C:\\micwait.log", "w");
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  IMMDeviceEnumerator *enumerator = nullptr;
  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
                                (void **)&enumerator);
  if (FAILED(hr)) {
    say("MMDeviceEnumerator: 0x%08lx\nRESULT: FAIL", (unsigned long)hr);
    return 1;
  }
  IMMDevice *device = nullptr;
  hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
  if (FAILED(hr)) {
    say("no microphone: 0x%08lx\nRESULT: SKIPPED", (unsigned long)hr);
    return 0;
  }
  IAudioClient *client = nullptr;
  hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void **)&client);
  if (FAILED(hr)) {
    say("Activate: 0x%08lx\nRESULT: FAIL", (unsigned long)hr);
    return 1;
  }
  WAVEFORMATEX *mix = nullptr;
  hr = client->GetMixFormat(&mix);
  say("GetMixFormat: 0x%08lx (%lu Hz, %u channels)", (unsigned long)hr, mix ? mix->nSamplesPerSec : 0,
      mix ? mix->nChannels : 0);
  if (FAILED(hr))
    return 1;

  DWORD t0 = GetTickCount();
  WAVEFORMATEX *closest = nullptr;
  hr = client->IsFormatSupported(AUDCLNT_SHAREMODE_SHARED, mix, &closest);
  DWORD check_ms = GetTickCount() - t0;
  say("IsFormatSupported: 0x%08lx after %lu ms", (unsigned long)hr, check_ms);

  t0 = GetTickCount();
  hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 10000000, 0, mix, nullptr);
  DWORD init_ms = GetTickCount() - t0;
  say("Initialize: 0x%08lx after %lu ms%s", (unsigned long)hr, init_ms,
      hr == E_ACCESSDENIED ? " (recording not allowed yet)" : "");

  // Not started, so nothing is ever recorded.
  client->Release();
  bool ok = check_ms < 2000 && init_ms < 8000;
  say(ok ? "RESULT: PASS (nothing waited for the answer)" : "RESULT: FAIL (waited for the answer)");
  if (logf)
    fclose(logf);
  return ok ? 0 : 1;
}
