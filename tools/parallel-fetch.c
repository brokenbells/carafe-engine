/* Fetches every URL on the command line at once, one thread each, through WinINet (what game
 * patchers use), reading each body to the end. Prints status, size and the start of each body;
 * exits non-zero if any request fails, isn't 200 or comes back empty. */
#include <windows.h>
#include <wininet.h>
#include <stdio.h>

struct job { const WCHAR *url; DWORD status; DWORD bytes; char start[64]; DWORD error; };

static HINTERNET session;

static DWORD WINAPI fetch(void *arg)
{
    struct job *job = arg;
    DWORD size = sizeof(job->status), read;
    char buffer[16384];
    HINTERNET request = InternetOpenUrlW(session, job->url, NULL, 0,
        INTERNET_FLAG_RELOAD | INTERNET_FLAG_NO_CACHE_WRITE | INTERNET_FLAG_NO_UI, 0);
    if (!request) { job->error = GetLastError(); return 0; }
    HttpQueryInfoW(request, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER, &job->status, &size, NULL);
    while (InternetReadFile(request, buffer, sizeof(buffer), &read) && read)
    {
        if (!job->bytes) memcpy(job->start, buffer, min(read, sizeof(job->start) - 1));
        job->bytes += read;
    }
    InternetCloseHandle(request);
    return 0;
}

int wmain(int argc, WCHAR **argv)
{
    struct job jobs[64] = {0};
    HANDLE threads[64];
    int count = min(argc - 1, 64), failed = 0, i;

    session = InternetOpenW(L"carafe-gate", INTERNET_OPEN_TYPE_PRECONFIG, NULL, NULL, 0);
    for (i = 0; i < count; i++)
    {
        jobs[i].url = argv[i + 1];
        threads[i] = CreateThread(NULL, 0, fetch, &jobs[i], 0, NULL);
    }
    WaitForMultipleObjects(count, threads, TRUE, INFINITE);
    for (i = 0; i < count; i++)
    {
        char *newline = strpbrk(jobs[i].start, "\r\n");
        if (newline) *newline = 0;
        printf("%lu %lu bytes %ls (%s)", jobs[i].status, jobs[i].bytes, jobs[i].url, jobs[i].start);
        if (jobs[i].error) printf(" error %lu", jobs[i].error);
        printf("\n");
        if (jobs[i].error || jobs[i].status != 200 || !jobs[i].bytes) failed = 1;
    }
    return failed;
}
