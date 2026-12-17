/* Sound decoder checks for the engine, written for this fix. Not shipped.
 *   sndtest aac <in.adts> <out.pcm> noconfig|config     raw AAC frames to the AAC decoder, with or without the 2-byte config
 *   sndtest wma <in.bin> <out.f32> <block> <rate> <channels> <avgbytes> wine|faudio
 *                                                       WMA 2 packets to the WMA decoder, described as Wine's test does
 *                                                       or as Wine's XAudio2 (FAudio) does for xWMA
 */
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mftransform.h>
#include <mferror.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

DEFINE_GUID(CLSID_AACDec, 0x32d186a7, 0x218f, 0x4c75, 0x88, 0x76, 0xdd, 0x77, 0x27, 0x3a, 0x89, 0x99);
DEFINE_GUID(CLSID_WMADec, 0x2eeb4adf, 0x4578, 0x4d10, 0xbc, 0xa7, 0xbb, 0x95, 0x5f, 0x56, 0x32, 0x0a);

static unsigned char *slurp(const char *path, size_t *len)
{
    FILE *f = fopen(path, "rb"); unsigned char *p;
    if (!f) { printf("cannot open %s\n", path); exit(2); }
    fseek(f, 0, SEEK_END); *len = ftell(f); fseek(f, 0, SEEK_SET);
    p = malloc(*len); fread(p, 1, *len, f); fclose(f); return p;
}

static IMFSample *make_sample(const unsigned char *data, DWORD len, LONGLONG time)
{
    IMFSample *s; IMFMediaBuffer *b; BYTE *p;
    MFCreateSample(&s); MFCreateMemoryBuffer(len, &b);
    IMFMediaBuffer_Lock(b, &p, NULL, NULL); memcpy(p, data, len); IMFMediaBuffer_Unlock(b);
    IMFMediaBuffer_SetCurrentLength(b, len); IMFSample_AddBuffer(s, b); IMFMediaBuffer_Release(b);
    IMFSample_SetSampleTime(s, time);
    return s;
}

static HRESULT pick_output(IMFTransform *t, const GUID *want)
{
    IMFMediaType *type; GUID sub; HRESULT hr; DWORD i;
    for (i = 0; SUCCEEDED(hr = IMFTransform_GetOutputAvailableType(t, 0, i, &type)); i++)
    {
        IMFMediaType_GetGUID(type, &MF_MT_SUBTYPE, &sub);
        if (IsEqualGUID(&sub, want))
        {
            hr = IMFTransform_SetOutputType(t, 0, type, 0);
            IMFMediaType_Release(type);
            return hr;
        }
        IMFMediaType_Release(type);
    }
    return hr;
}

static HRESULT drain(IMFTransform *t, const GUID *want, FILE *out, size_t *total)
{
    MFT_OUTPUT_STREAM_INFO info = {0};
    HRESULT hr;
    for (;;)
    {
        MFT_OUTPUT_DATA_BUFFER o = {0}; DWORD status = 0, cur = 0; IMFSample *s; IMFMediaBuffer *b; BYTE *p;
        IMFTransform_GetOutputStreamInfo(t, 0, &info);
        MFCreateSample(&s); MFCreateMemoryBuffer(info.cbSize ? info.cbSize : 0x20000, &b);
        IMFSample_AddBuffer(s, b); o.pSample = s;
        hr = IMFTransform_ProcessOutput(t, 0, 1, &o, &status);
        if (hr == S_OK)
        {
            IMFMediaBuffer_Lock(b, &p, NULL, &cur); fwrite(p, 1, cur, out); IMFMediaBuffer_Unlock(b); *total += cur;
        }
        IMFMediaBuffer_Release(b); IMFSample_Release(s);
        if (hr == MF_E_TRANSFORM_STREAM_CHANGE) { printf("output format changed, choosing again\n"); hr = pick_output(t, want); if (SUCCEEDED(hr)) continue; }
        if (hr != S_OK) return hr;
    }
}

static int run_aac(char **a)
{
    static const int rates[] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350};
    size_t len, pos = 0, total = 0; unsigned char *d = slurp(a[0], &len);
    int with_config = !strcmp(a[2], "config"), frames = 0, in_errors = 0, rate, ch, idx;
    BYTE ud[14] = {0, 0, 0x29, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    IMFTransform *t; IMFMediaType *in; HRESULT hr; FILE *out = fopen(a[1], "wb");
    LONGLONG time = 0;

    if (len < 7 || d[0] != 0xff || (d[1] & 0xf0) != 0xf0) { printf("not an ADTS file\n"); return 2; }
    idx = (d[2] >> 2) & 0xf; rate = rates[idx]; ch = ((d[2] & 1) << 2) | (d[3] >> 6);
    ud[12] = (2 << 3) | (idx >> 1); ud[13] = ((idx & 1) << 7) | (ch << 3);
    printf("stream: AAC-LC %d Hz, %d channels; decoder gets %s\n", rate, ch, with_config ? "the 2-byte config" : "NO config");

    hr = CoCreateInstance(&CLSID_AACDec, NULL, CLSCTX_INPROC_SERVER, &IID_IMFTransform, (void **)&t);
    printf("create AAC decoder: %#lx\n", hr); if (FAILED(hr)) return 1;
    MFCreateMediaType(&in);
    IMFMediaType_SetGUID(in, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    IMFMediaType_SetGUID(in, &MF_MT_SUBTYPE, &MFAudioFormat_AAC);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_NUM_CHANNELS, ch);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    IMFMediaType_SetUINT32(in, &MF_MT_AAC_PAYLOAD_TYPE, 0);
    IMFMediaType_SetUINT32(in, &MF_MT_AAC_AUDIO_PROFILE_LEVEL_INDICATION, 0x29);
    IMFMediaType_SetBlob(in, &MF_MT_USER_DATA, ud, with_config ? 14 : 12);
    hr = IMFTransform_SetInputType(t, 0, in, 0);
    printf("SetInputType: %#lx\n", hr); if (FAILED(hr)) return 1;
    hr = pick_output(t, &MFAudioFormat_PCM);
    printf("SetOutputType (PCM): %#lx\n", hr); if (FAILED(hr)) return 1;
    IMFTransform_ProcessMessage(t, MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);

    while (pos + 7 <= len && d[pos] == 0xff && (d[pos + 1] & 0xf0) == 0xf0)
    {
        int hdr = (d[pos + 1] & 1) ? 7 : 9;
        int flen = ((d[pos + 3] & 3) << 11) | (d[pos + 4] << 3) | (d[pos + 5] >> 5);
        IMFSample *s;
        if (flen <= hdr || pos + flen > len) break;
        s = make_sample(d + pos + hdr, flen - hdr, time);
        hr = IMFTransform_ProcessInput(t, 0, s, 0);
        if (hr == MF_E_NOTACCEPTING) { drain(t, &MFAudioFormat_PCM, out, &total); hr = IMFTransform_ProcessInput(t, 0, s, 0); }
        if (FAILED(hr)) { if (!in_errors++) printf("ProcessInput: %#lx (frame %d)\n", hr, frames); }
        IMFSample_Release(s);
        hr = drain(t, &MFAudioFormat_PCM, out, &total);
        if (hr != MF_E_TRANSFORM_NEED_MORE_INPUT && !in_errors++) printf("ProcessOutput: %#lx (frame %d)\n", hr, frames);
        frames++; pos += flen; time += 10000000LL * 1024 / rate;
    }
    IMFTransform_ProcessMessage(t, MFT_MESSAGE_COMMAND_DRAIN, 0);
    drain(t, &MFAudioFormat_PCM, out, &total);
    fclose(out);
    printf("RESULT aac frames_in=%d errors=%d pcm_bytes=%u rate=%d channels=%d\n", frames, in_errors, (unsigned)total, rate, ch);
    return 0;
}

static int run_wma(char **a)
{
    static const BYTE wine_data[10] = {0, 0x44, 0, 0, 0x17, 0, 0, 0, 0, 0};
    static const BYTE faudio_data[16] = {0, 0, 0, 0, 31, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    size_t len, pos, total = 0; unsigned char *d = slurp(a[0], &len);
    int block = atoi(a[2]), rate = atoi(a[3]), ch = atoi(a[4]), avg = atoi(a[5]), faudio = !strcmp(a[6], "faudio");
    int packets = 0, errors = 0;
    IMFTransform *t; IMFMediaType *in; HRESULT hr; FILE *out = fopen(a[1], "wb");

    hr = CoCreateInstance(&CLSID_WMADec, NULL, CLSCTX_INPROC_SERVER, &IID_IMFTransform, (void **)&t);
    printf("create WMA decoder: %#lx\n", hr); if (FAILED(hr)) return 1;
    MFCreateMediaType(&in);
    IMFMediaType_SetGUID(in, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    if (faudio) IMFMediaType_SetBlob(in, &MF_MT_USER_DATA, faudio_data, sizeof(faudio_data));
    else IMFMediaType_SetBlob(in, &MF_MT_USER_DATA, wine_data, sizeof(wine_data));
    IMFMediaType_SetGUID(in, &MF_MT_SUBTYPE, &MFAudioFormat_WMAudioV8);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_BLOCK_ALIGNMENT, block);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_AVG_BYTES_PER_SECOND, avg);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_NUM_CHANNELS, ch);
    IMFMediaType_SetUINT32(in, &MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
    hr = IMFTransform_SetInputType(t, 0, in, 0);
    printf("SetInputType: %#lx\n", hr); if (FAILED(hr)) return 1;
    hr = pick_output(t, &MFAudioFormat_Float);
    printf("SetOutputType (float): %#lx\n", hr); if (FAILED(hr)) return 1;
    IMFTransform_ProcessMessage(t, MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);

    for (pos = 0; pos + block <= len; pos += block, packets++)
    {
        IMFSample *s = make_sample(d + pos, block, 0);
        hr = IMFTransform_ProcessInput(t, 0, s, 0);
        if (hr == MF_E_NOTACCEPTING) { drain(t, &MFAudioFormat_Float, out, &total); hr = IMFTransform_ProcessInput(t, 0, s, 0); }
        if (FAILED(hr) && !errors++) printf("ProcessInput: %#lx (packet %d)\n", hr, packets);
        IMFSample_Release(s);
        hr = drain(t, &MFAudioFormat_Float, out, &total);
        if (hr != MF_E_TRANSFORM_NEED_MORE_INPUT && !errors++) printf("ProcessOutput: %#lx (packet %d)\n", hr, packets);
    }
    IMFTransform_ProcessMessage(t, MFT_MESSAGE_COMMAND_DRAIN, 0);
    drain(t, &MFAudioFormat_Float, out, &total);
    fclose(out);
    printf("RESULT wma packets_in=%d errors=%d float_bytes=%u rate=%d channels=%d\n", packets, errors, (unsigned)total, rate, ch);
    return 0;
}

int main(int argc, char **argv)
{
    int r = 2;
    setvbuf(stdout, NULL, _IONBF, 0);
    CoInitializeEx(NULL, COINIT_MULTITHREADED); MFStartup(MF_VERSION, MFSTARTUP_FULL);
    if (argc == 5 && !strcmp(argv[1], "aac")) r = run_aac(argv + 2);
    else if (argc == 9 && !strcmp(argv[1], "wma")) r = run_wma(argv + 2);
    else printf("usage: see the top of sndtest.c\n");
    return r;
}
