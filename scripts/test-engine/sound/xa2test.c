/* Plays one xWMA-style buffer (WMA 2 packets, as in an .xwm file) through XAudio2 with the volume at zero, and
 * reports whether XAudio2 decoded and played it to the end. Written for this fix. Not shipped.
 *   xa2test <in.bin> <block> <rate> <channels> <avgbytes> <decoded 16-bit bytes>
 */
#define COBJMACROS
#include <windows.h>
#include <xaudio2.h>
#include <stdio.h>
#include <stdlib.h>

static volatile LONG buffer_ended, stream_ended, voice_errors, buffer_started; static volatile HRESULT last_error;
static void WINAPI cb_pass_start(IXAudio2VoiceCallback *c, UINT32 n) {}
static void WINAPI cb_pass_end(IXAudio2VoiceCallback *c) {}
static void WINAPI cb_stream_end(IXAudio2VoiceCallback *c) { InterlockedIncrement(&stream_ended); }
static void WINAPI cb_buffer_start(IXAudio2VoiceCallback *c, void *ctx) { InterlockedIncrement(&buffer_started); }
static void WINAPI cb_buffer_end(IXAudio2VoiceCallback *c, void *ctx) { InterlockedIncrement(&buffer_ended); }
static void WINAPI cb_loop_end(IXAudio2VoiceCallback *c, void *ctx) {}
static void WINAPI cb_error(IXAudio2VoiceCallback *c, void *ctx, HRESULT hr) { last_error = hr; InterlockedIncrement(&voice_errors); }
static IXAudio2VoiceCallbackVtbl vtbl = {cb_pass_start, cb_pass_end, cb_stream_end, cb_buffer_start, cb_buffer_end, cb_loop_end, cb_error};
static IXAudio2VoiceCallback callback = {&vtbl};

int main(int argc, char **argv)
{
    IXAudio2 *xa; IXAudio2MasteringVoice *master; IXAudio2SourceVoice *voice;
    WAVEFORMATEX fmt = {0}; XAUDIO2_BUFFER buf = {0}; XAUDIO2_BUFFER_WMA wma = {0}; XAUDIO2_VOICE_STATE state = {0};
    UINT32 cumulative[4096]; FILE *f; long len; BYTE *data; HRESULT hr; int i, packets, block, decoded;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc != 7) { printf("usage: see the top of xa2test.c\n"); return 2; }
    f = fopen(argv[1], "rb"); if (!f) { printf("cannot open %s\n", argv[1]); return 2; }
    fseek(f, 0, SEEK_END); len = ftell(f); fseek(f, 0, SEEK_SET); data = malloc(len); fread(data, 1, len, f); fclose(f);
    block = atoi(argv[2]); decoded = atoi(argv[6]); packets = len / block;
    fmt.wFormatTag = 0x161; fmt.nBlockAlign = block; fmt.nSamplesPerSec = atoi(argv[3]); fmt.nChannels = atoi(argv[4]);
    fmt.nAvgBytesPerSec = atoi(argv[5]); fmt.wBitsPerSample = 16; fmt.cbSize = 0;
    for (i = 0; i < packets; i++) cumulative[i] = (UINT32)((long long)decoded * (i + 1) / packets) & ~(fmt.nChannels * 2 - 1);

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    hr = XAudio2Create(&xa, 0, XAUDIO2_DEFAULT_PROCESSOR); printf("XAudio2Create: %#lx\n", hr); if (FAILED(hr)) return 1;
    if (getenv("XA2_LOG")) { XAUDIO2_DEBUG_CONFIGURATION cfg = {0}; cfg.TraceMask = 0x1 | 0x2 | 0x4; IXAudio2_SetDebugConfiguration(xa, &cfg, NULL); }
    hr = IXAudio2_CreateMasteringVoice(xa, &master, XAUDIO2_DEFAULT_CHANNELS, XAUDIO2_DEFAULT_SAMPLERATE, 0, NULL, NULL, AudioCategory_GameEffects);
    printf("CreateMasteringVoice: %#lx\n", hr); if (FAILED(hr)) return 1;
    IXAudio2MasteringVoice_SetVolume(master, 0.0f, XAUDIO2_COMMIT_NOW);   /* silent: nobody should hear a test */
    hr = IXAudio2_CreateSourceVoice(xa, &voice, &fmt, 0, XAUDIO2_DEFAULT_FREQ_RATIO, &callback, NULL, NULL);
    printf("CreateSourceVoice (WMA 2, %d Hz, %d ch, block %d): %#lx\n", (int)fmt.nSamplesPerSec, fmt.nChannels, block, hr);
    if (FAILED(hr)) return 1;
    buf.Flags = 0; buf.AudioBytes = packets * block; buf.pAudioData = data;
    wma.pDecodedPacketCumulativeBytes = cumulative; wma.PacketCount = packets;
    hr = IXAudio2SourceVoice_SubmitSourceBuffer(voice, &buf, &wma); printf("SubmitSourceBuffer (%d packets): %#lx\n", packets, hr);
    if (FAILED(hr)) return 1;
    hr = IXAudio2SourceVoice_Start(voice, 0, XAUDIO2_COMMIT_NOW); printf("Start: %#lx\n", hr);
    {
        DWORD t0 = GetTickCount(), ended_at = 0; UINT64 most = 0;
        for (i = 0; i < 500 && !voice_errors; i++)
        {
            Sleep(10);
            IXAudio2SourceVoice_GetState(voice, &state, 0);
            if (state.SamplesPlayed > most) most = state.SamplesPlayed;
            if (buffer_ended && !ended_at) ended_at = GetTickCount() - t0;
            if (buffer_ended && i > 20 && GetTickCount() - t0 > ended_at + 200) break;
        }
        printf("RESULT xaudio2 buffer_started=%ld buffer_ended=%ld voice_errors=%ld last_error=%#lx samples_played=%u expected=%d buffer_ended_after_ms=%lu\n",
               buffer_started, buffer_ended, voice_errors, (long)last_error, (unsigned)most, decoded / (fmt.nChannels * 2), ended_at);
    }
    IXAudio2SourceVoice_DestroyVoice(voice); IXAudio2MasteringVoice_DestroyVoice(master); IXAudio2_Release(xa);
    return 0;
}
