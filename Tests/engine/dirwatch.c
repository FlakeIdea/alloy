// Watches a folder the way store launchers do (ReadDirectoryChangesW, and FindFirstChangeNotification), then makes a
// file in it from another thread. Windows reports the new file within moments. A Wine built without file-change
// notifications reports nothing: a launcher waiting for its downloader's or helper's file then waits for nothing.
// Prints RESULT: PASS when both kinds of watch report the change within 5 seconds.
#include <windows.h>
#include <stdio.h>

static char dir[MAX_PATH];

static DWORD WINAPI writer(void *arg) {
    char path[MAX_PATH];
    Sleep(500);
    snprintf(path, sizeof(path), "%s\\%s", dir, (const char *)arg);
    HANDLE f = CreateFileA(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    if (f != INVALID_HANDLE_VALUE) { DWORD n; WriteFile(f, "x", 1, &n, NULL); CloseHandle(f); }
    return 0;
}

int main(void) {
    char tmp[MAX_PATH];
    setvbuf(stdout, NULL, _IONBF, 0);
    GetTempPathA(sizeof(tmp), tmp);
    snprintf(dir, sizeof(dir), "%salloy-dirwatch-%lu", tmp, GetCurrentProcessId());
    CreateDirectoryA(dir, NULL);
    int ok = 1;

    HANDLE h = CreateFileA(dir, FILE_LIST_DIRECTORY, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                           OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED, NULL);
    char buf[4096]; OVERLAPPED ov = {0}; ov.hEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
    BOOL started = ReadDirectoryChangesW(h, buf, sizeof(buf), FALSE, FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_LAST_WRITE,
                                         NULL, &ov, NULL);
    printf("ReadDirectoryChangesW started=%d error=%lu\n", started, started ? 0 : GetLastError());
    HANDLE t = CreateThread(NULL, 0, writer, (void *)"one.txt", 0, NULL);
    DWORD w = started ? WaitForSingleObject(ov.hEvent, 5000) : WAIT_FAILED, got = 0;
    if (w == WAIT_OBJECT_0) GetOverlappedResult(h, &ov, &got, FALSE);
    printf("ReadDirectoryChangesW wait=%lu bytes=%lu\n", w, got);
    if (w != WAIT_OBJECT_0 || got == 0) ok = 0;
    else { FILE_NOTIFY_INFORMATION *i = (FILE_NOTIFY_INFORMATION *)buf; printf("first change: action=%lu name=%.*ls\n", i->Action, (int)(i->FileNameLength / 2), i->FileName); }
    WaitForSingleObject(t, 3000); CloseHandle(t); CancelIo(h); CloseHandle(h);

    HANDLE c = FindFirstChangeNotificationA(dir, FALSE, FILE_NOTIFY_CHANGE_FILE_NAME);
    printf("FindFirstChangeNotification ok=%d\n", c != INVALID_HANDLE_VALUE);
    t = CreateThread(NULL, 0, writer, (void *)"two.txt", 0, NULL);
    w = c != INVALID_HANDLE_VALUE ? WaitForSingleObject(c, 5000) : WAIT_FAILED;
    printf("FindFirstChangeNotification wait=%lu\n", w);
    if (w != WAIT_OBJECT_0) ok = 0;
    WaitForSingleObject(t, 3000);
    if (c != INVALID_HANDLE_VALUE) FindCloseChangeNotification(c);

    char p[MAX_PATH];
    snprintf(p, sizeof(p), "%s\\one.txt", dir); DeleteFileA(p);
    snprintf(p, sizeof(p), "%s\\two.txt", dir); DeleteFileA(p);
    RemoveDirectoryA(dir);
    printf(ok ? "RESULT: PASS\n" : "RESULT: FAIL\n");
    return !ok;
}
