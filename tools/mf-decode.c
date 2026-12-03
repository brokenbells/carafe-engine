/* Decodes the first video frame of a file through Media Foundation's source reader, the way
 * games play intros and cutscenes. Prints the frame's size; exits non-zero if nothing decodes.
 * Built with mingw-w64 by the release gates and run inside Wine. */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <stdio.h>

static const GUID *const formats[] = { &MFVideoFormat_RGB32, &MFVideoFormat_NV12 };

int wmain(int argc, WCHAR **argv)
{
    IMFAttributes *attributes = NULL;
    IMFSourceReader *reader = NULL;
    IMFMediaType *type = NULL;
    HRESULT hr;
    int i;

    if (argc < 2) { fprintf(stderr, "usage: mf-decode <file>\n"); return 2; }
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr = MFStartup(MF_VERSION, MFSTARTUP_FULL))) { fprintf(stderr, "MFStartup: %#lx\n", hr); return 1; }
    MFCreateAttributes(&attributes, 1);
    IMFAttributes_SetUINT32(attributes, &MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
    if (FAILED(hr = MFCreateSourceReaderFromURL(argv[1], attributes, &reader)))
    {
        fprintf(stderr, "MFCreateSourceReaderFromURL: %#lx\n", hr);
        return 1;
    }

    MFCreateMediaType(&type);
    IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    for (i = 0, hr = E_FAIL; i < 2 && FAILED(hr); i++)
    {
        IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, formats[i]);
        hr = IMFSourceReader_SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, NULL, type);
    }
    if (FAILED(hr)) { fprintf(stderr, "no decoder for the video stream: %#lx\n", hr); return 1; }

    for (i = 0; i < 100; i++)
    {
        IMFSample *sample = NULL;
        IMFMediaBuffer *buffer = NULL;
        DWORD stream, flags, length = 0;
        LONGLONG time;

        hr = IMFSourceReader_ReadSample(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &stream, &flags, &time, &sample);
        if (FAILED(hr)) { fprintf(stderr, "ReadSample: %#lx\n", hr); return 1; }
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
        if (!sample) continue;
        IMFSample_ConvertToContiguousBuffer(sample, &buffer);
        IMFMediaBuffer_GetCurrentLength(buffer, &length);
        printf("decoded a video frame: %lu bytes\n", length);
        return length > 0 ? 0 : 1;
    }
    fprintf(stderr, "no video frame decoded\n");
    return 1;
}
