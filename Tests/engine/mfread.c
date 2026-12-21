/* Opens a media file with Media Foundation's source reader, asks for decoded video (NV12, else RGB32) and PCM audio
   (float with "float" as the second argument), and reads every sample: the path a game's video player takes. Prints
   what arrived and how fast.
   Build: x86_64-w64-mingw32-gcc -O1 -static -municode mfread.c -o mfread.exe -lmfreadwrite -lmfplat -lmfuuid -lole32 */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <stdio.h>

int wmain(int argc, WCHAR **argv)
{
    IMFSourceReader *reader = NULL; IMFMediaType *type = NULL, *native = NULL; IMFAttributes *attr = NULL;
    HRESULT hr; DWORD stream, flags; LONGLONG ts, last = 0; IMFSample *sample;
    unsigned video = 0, audio = 0; UINT32 w = 0, h = 0; GUID sub; DWORD start;
    int have_video = 0, have_audio = 0;

    if (argc < 2) return 2;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr = MFStartup(MF_VERSION, MFSTARTUP_FULL))) { printf("MFStartup FAILED 0x%08lx\n", hr); return 1; }
    MFCreateAttributes(&attr, 1);
    IMFAttributes_SetUINT32(attr, &MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
    if (FAILED(hr = MFCreateSourceReaderFromURL(argv[1], attr, &reader))) { printf("open FAILED 0x%08lx\n", hr); return 1; }
    printf("opened\n");

    if (SUCCEEDED(IMFSourceReader_GetNativeMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &native)))
    {
        UINT64 size = 0;
        IMFMediaType_GetGUID(native, &MF_MT_SUBTYPE, &sub);
        IMFMediaType_GetUINT64(native, &MF_MT_FRAME_SIZE, &size); w = size >> 32; h = (UINT32)size;
        printf("video stream: subtype %08lx (%.4s), %ux%u\n", sub.Data1, (char *)&sub.Data1, w, h);
        IMFMediaType_Release(native); have_video = 1;
        MFCreateMediaType(&type);
        IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
        IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, &MFVideoFormat_NV12);
        hr = IMFSourceReader_SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, NULL, type);
        if (FAILED(hr))
        {
            IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, &MFVideoFormat_RGB32);
            hr = IMFSourceReader_SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, NULL, type);
        }
        printf("decoded video output: %s (0x%08lx)\n", FAILED(hr) ? "FAILED" : "ok", hr);
        IMFMediaType_Release(type);
    }
    else printf("no video stream\n");
    if (SUCCEEDED(IMFSourceReader_GetNativeMediaType(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0, &native)))
    {
        IMFMediaType_GetGUID(native, &MF_MT_SUBTYPE, &sub);
        printf("audio stream: subtype %08lx\n", sub.Data1);
        IMFMediaType_Release(native); have_audio = 1;
        MFCreateMediaType(&type);
        IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
        IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, argc > 2 && !wcscmp(argv[2], L"float") ? &MFAudioFormat_Float : &MFAudioFormat_PCM);
        hr = IMFSourceReader_SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, NULL, type);
        printf("decoded audio output: %s (0x%08lx)\n", FAILED(hr) ? "FAILED" : "ok", hr);
        IMFMediaType_Release(type);
    }
    else printf("no audio stream\n");

    start = GetTickCount();
    if (have_video) for (;;)
    {
        sample = NULL;
        hr = IMFSourceReader_ReadSample(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &stream, &flags, &ts, &sample);
        if (FAILED(hr)) { printf("video read FAILED 0x%08lx after %u frames\n", hr, video); break; }
        if (sample)
        {
            DWORD len = 0; IMFSample_GetTotalLength(sample, &len);
            if (!video) printf("first video frame: %lu bytes\n", len);
            video++; last = ts; IMFSample_Release(sample);
        }
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    start = GetTickCount() - start;
    printf("video frames decoded: %u, last at %.2f s, in %.2f s (%.0f frames a second)\n", video, last / 1e7, start / 1e3,
           start ? video * 1000.0 / start : 0.0);
    if (have_audio) for (;;)
    {
        sample = NULL;
        hr = IMFSourceReader_ReadSample(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0, &stream, &flags, &ts, &sample);
        if (FAILED(hr)) { printf("audio read FAILED 0x%08lx\n", hr); break; }
        if (sample) { audio++; last = ts; IMFSample_Release(sample); }
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    printf("audio blocks decoded: %u, last at %.2f s\n", audio, last / 1e7);
    printf((have_video && video > 0 && (!have_audio || audio > 0)) ? "RESULT: plays\n" : "RESULT: does NOT play\n");
    return 0;
}
