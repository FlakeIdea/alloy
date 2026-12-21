// Plays a media file the way Unreal Engine 4's media player does on Windows (WmfMedia): a Media Foundation
// media session with a topology from the file's source to sample grabber sinks (video as RGB32 or NV12, audio
// as float PCM), timed by the session's clock. Prints each session event, how many samples arrived and how long
// it took, then "RESULT: plays" or "RESULT: stalls".
//
// Build: x86_64-w64-mingw32-g++ -O1 -static -municode mfsession.cpp -o mfsession.exe -lmf -lmfplat -lmfuuid -lole32 -luuid
// Run:   mfsession.exe <file> [nv12] [pcm] [sar] [twice]
//        nv12  asks for NV12 video instead of RGB32
//        pcm   asks for 16-bit PCM audio (what Unreal Engine 4's media player asks for) instead of float
//        sar   sends audio to the audio renderer (the speakers), as Unreal Engine 4's startup movies do; muted
//        twice plays the file, closes the session and plays it again in a new one (a game's second movie)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mferror.h>
#include <stdio.h>
#include <wchar.h>

struct Grabber : public IMFSampleGrabberSinkCallback {
  const char *name;
  volatile LONG samples = 0;
  LONGLONG last = 0;
  explicit Grabber(const char *n) : name(n) {}
  STDMETHODIMP QueryInterface(REFIID riid, void **ppv) override {
    if (riid == IID_IUnknown || riid == IID_IMFClockStateSink || riid == IID_IMFSampleGrabberSinkCallback) {
      *ppv = static_cast<IMFSampleGrabberSinkCallback *>(this);
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return 2; }   // lives for the whole program
  STDMETHODIMP_(ULONG) Release() override { return 1; }
  STDMETHODIMP OnClockStart(MFTIME, LONGLONG) override { return S_OK; }
  STDMETHODIMP OnClockStop(MFTIME) override { return S_OK; }
  STDMETHODIMP OnClockPause(MFTIME) override { return S_OK; }
  STDMETHODIMP OnClockRestart(MFTIME) override { return S_OK; }
  STDMETHODIMP OnClockSetRate(MFTIME, float) override { return S_OK; }
  STDMETHODIMP OnSetPresentationClock(IMFPresentationClock *) override { return S_OK; }
  STDMETHODIMP OnProcessSample(REFGUID, DWORD, LONGLONG time, LONGLONG, const BYTE *, DWORD size) override {
    if (InterlockedIncrement(&samples) == 1)
      printf("%s: first sample, %lu bytes\n", name, size);
    last = time;
    return S_OK;
  }
  STDMETHODIMP OnShutdown() override { return S_OK; }
};

static const char *event_name(MediaEventType t) {
  switch (t) {
  case MESessionTopologySet: return "TopologySet";
  case MESessionTopologyStatus: return "TopologyStatus";
  case MESessionStarted: return "Started";
  case MESessionEnded: return "Ended";
  case MESessionClosed: return "Closed";
  case MESessionStopped: return "Stopped";
  case MESessionCapabilitiesChanged: return "CapabilitiesChanged";
  case MESessionNotifyPresentationTime: return "NotifyPresentationTime";
  case MEEndOfPresentation: return "EndOfPresentation";
  case MESessionStreamSinkFormatChanged: return "StreamSinkFormatChanged";
  case MEError: return "Error";
  default: return "other";
  }
}

static bool play(const wchar_t *url, bool nv12, bool pcm, bool sar, int round) {
  Grabber video("video"), audio("audio");
  IMFSourceResolver *resolver = nullptr;
  IUnknown *unk = nullptr;
  IMFMediaSource *source = nullptr;
  IMFPresentationDescriptor *pd = nullptr;
  IMFTopology *topo = nullptr;
  IMFMediaSession *session = nullptr;
  MF_OBJECT_TYPE ot;
  HRESULT hr;
  DWORD count = 0, t0 = GetTickCount(), ended_at = 0;
  bool started = false, ended = false, failed = false, has_audio = false;

  printf("--- round %d: video %s, audio %s\n", round, nv12 ? "NV12" : "RGB32", sar ? "audio renderer" : pcm ? "16-bit PCM" : "float");
  MFCreateSourceResolver(&resolver);
  if (FAILED(hr = resolver->CreateObjectFromURL(url, MF_RESOLUTION_MEDIASOURCE, nullptr, &ot, &unk))) {
    printf("open FAILED 0x%08lx\n", hr);
    return false;
  }
  unk->QueryInterface(IID_IMFMediaSource, (void **)&source);
  source->CreatePresentationDescriptor(&pd);
  pd->GetStreamDescriptorCount(&count);
  MFCreateTopology(&topo);
  for (DWORD i = 0; i < count; i++) {
    BOOL selected = FALSE;
    IMFStreamDescriptor *sd = nullptr;
    IMFMediaTypeHandler *handler = nullptr;
    IMFMediaType *out = nullptr;
    IMFActivate *act = nullptr;
    IMFTopologyNode *src = nullptr, *dst = nullptr;
    GUID major;
    Grabber *g;
    pd->GetStreamDescriptorByIndex(i, &selected, &sd);
    sd->GetMediaTypeHandler(&handler);
    handler->GetMajorType(&major);
    MFCreateMediaType(&out);
    out->SetGUID(MF_MT_MAJOR_TYPE, major);
    if (major == MFMediaType_Video) {
      out->SetGUID(MF_MT_SUBTYPE, nv12 ? MFVideoFormat_NV12 : MFVideoFormat_RGB32);
      g = &video;
    } else if (major == MFMediaType_Audio) {
      out->SetGUID(MF_MT_SUBTYPE, pcm ? MFAudioFormat_PCM : MFAudioFormat_Float);
      if (pcm) out->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
      g = &audio;
    } else {
      pd->DeselectStream(i);
      continue;
    }
    if (!selected) pd->SelectStream(i);
    if (g == &audio && sar) {
      if (FAILED(hr = MFCreateAudioRendererActivate(&act))) {
        printf("audio renderer FAILED 0x%08lx\n", hr);
        return false;
      }
    } else if (FAILED(hr = MFCreateSampleGrabberSinkActivate(out, g, &act))) {
      printf("sample grabber FAILED 0x%08lx\n", hr);
      return false;
    }
    MFCreateTopologyNode(MF_TOPOLOGY_SOURCESTREAM_NODE, &src);
    src->SetUnknown(MF_TOPONODE_SOURCE, source);
    src->SetUnknown(MF_TOPONODE_PRESENTATION_DESCRIPTOR, pd);
    src->SetUnknown(MF_TOPONODE_STREAM_DESCRIPTOR, sd);
    topo->AddNode(src);
    MFCreateTopologyNode(MF_TOPOLOGY_OUTPUT_NODE, &dst);
    dst->SetObject(act);
    dst->SetUINT32(MF_TOPONODE_STREAMID, 0);
    dst->SetUINT32(MF_TOPONODE_NOSHUTDOWN_ON_REMOVE, FALSE);
    topo->AddNode(dst);
    src->ConnectOutput(0, dst, 0);
    if (g == &audio && !sar) has_audio = true;
    printf("stream %lu: %s -> %s\n", i, g->name, g == &audio && sar ? "audio renderer" : "sample grabber");
  }

  MFCreateMediaSession(nullptr, &session);
  if (FAILED(hr = session->SetTopology(0, topo))) {
    printf("SetTopology FAILED 0x%08lx\n", hr);
    return false;
  }
  PROPVARIANT start;
  PropVariantInit(&start);
  while (GetTickCount() - t0 < 30000) {
    IMFMediaEvent *ev = nullptr;
    MediaEventType type;
    HRESULT status;
    hr = session->GetEvent(MF_EVENT_FLAG_NO_WAIT, &ev);
    if (hr == MF_E_NO_EVENTS_AVAILABLE) {
      Sleep(10);
      continue;
    }
    if (FAILED(hr)) {
      printf("GetEvent FAILED 0x%08lx\n", hr);
      failed = true;
      break;
    }
    ev->GetType(&type);
    ev->GetStatus(&status);
    printf("%6lu ms  %s (%lu) status 0x%08lx\n", GetTickCount() - t0, event_name(type), type, status);
    if (type == MESessionTopologyStatus) {
      UINT32 st = 0;
      ev->GetUINT32(MF_EVENT_TOPOLOGY_STATUS, &st);
      if (st == MF_TOPOSTATUS_READY && !started) {
        if (sar) {
          IMFSimpleAudioVolume *volume = nullptr;
          hr = MFGetService(session, MR_POLICY_VOLUME_SERVICE, IID_IMFSimpleAudioVolume, (void **)&volume);
          if (SUCCEEDED(hr)) {
            hr = volume->SetMute(TRUE);
            volume->Release();
          }
          printf("        mute: 0x%08lx\n", hr);
        }
        hr = session->Start(&GUID_NULL, &start);
        printf("        Start: 0x%08lx\n", hr);
        started = true;
      }
    }
    if (FAILED(status) || type == MEError) failed = true;
    ev->Release();
    if (type == MESessionEnded) {
      ended = true;
      ended_at = GetTickCount() - t0;
      break;
    }
    if (failed) break;
  }
  printf("video samples: %ld (last at %.2f s), audio samples: %ld (last at %.2f s)\n", video.samples,
         video.last / 1e7, audio.samples, audio.last / 1e7);
  if (ended) printf("ended after %lu ms\n", ended_at);

  session->Close();
  for (DWORD t1 = GetTickCount(); GetTickCount() - t1 < 5000;) {
    IMFMediaEvent *ev = nullptr;
    MediaEventType type;
    if (session->GetEvent(MF_EVENT_FLAG_NO_WAIT, &ev) == MF_E_NO_EVENTS_AVAILABLE) {
      Sleep(10);
      continue;
    }
    if (!ev) break;
    ev->GetType(&type);
    ev->Release();
    if (type == MESessionClosed) {
      printf("closed after %lu ms\n", GetTickCount() - t1);
      break;
    }
  }
  session->Shutdown();
  source->Shutdown();
  return ended && !failed && video.samples > 0 && (audio.samples > 0 || !has_audio);
}

int wmain(int argc, wchar_t **argv) {
  bool nv12 = false, pcm = false, sar = false, twice = false, ok = true;
  if (argc < 2) return 2;
  for (int i = 2; i < argc; i++) {
    if (!wcscmp(argv[i], L"nv12")) nv12 = true;
    if (!wcscmp(argv[i], L"twice")) twice = true;
    if (!wcscmp(argv[i], L"pcm")) pcm = true;
    if (!wcscmp(argv[i], L"sar")) sar = true;
  }
  setvbuf(stdout, nullptr, _IONBF, 0);
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_FULL);
  if (FAILED(hr)) {
    printf("MFStartup FAILED 0x%08lx\n", hr);
    return 1;
  }
  ok = play(argv[1], nv12, pcm, sar, 1);
  if (ok && twice) ok = play(argv[1], nv12, pcm, sar, 2);
  MFShutdown();
  printf("RESULT: %s\n", ok ? "plays" : "stalls");
  return ok ? 0 : 1;
}
