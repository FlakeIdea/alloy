/* staleiosb: engine test. An overlapped read is left pending with its status block in a page of its own; the page is
 * freed, then the read is completed from another thread while the first thread is busy. Windows drops the store into
 * the freed block and the program goes on. Wine wrote it from the signal stack and killed the thread ("nested
 * exception on signal stack"), leaving the process hanging (Steam's updater, 4 reports).
 * Prints "RESULT: survived" when the main thread is still alive afterwards. */
#include <windows.h>
#include <winternl.h>
#include <stdio.h>

NTSTATUS WINAPI NtReadFile(HANDLE, HANDLE, PIO_APC_ROUTINE, PVOID, PIO_STATUS_BLOCK, PVOID, ULONG, PLARGE_INTEGER, PULONG);

static HANDLE server_end, client_end;
static volatile LONG go, done;

static DWORD WINAPI writer(void *arg) {
    DWORD n;
    while (!go) Sleep(1);
    Sleep(50);
    WriteFile(client_end, "hello", 5, &n, NULL);
    Sleep(300);
    done = 1;
    return 0;
}

int main(void) {
    static char buffer[64];
    const char *name = "\\\\.\\pipe\\alloy-staleiosb";
    server_end = CreateNamedPipeA(name, PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED, PIPE_TYPE_BYTE, 1, 4096, 4096, 0, NULL);
    client_end = CreateFileA(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (server_end == INVALID_HANDLE_VALUE || client_end == INVALID_HANDLE_VALUE) { printf("RESULT: setup failed %lu\n", GetLastError()); return 2; }
    IO_STATUS_BLOCK *io = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    LARGE_INTEGER off = {0};
    NTSTATUS st = NtReadFile(server_end, NULL, NULL, NULL, io, buffer, sizeof buffer, &off, NULL);
    printf("NtReadFile: %08lx (pending is 00000103)\n", (unsigned long)st);
    HANDLE t = CreateThread(NULL, 0, writer, NULL, 0, NULL);
    VirtualFree(io, 0, MEM_RELEASE);          /* the status block is gone before the read finishes */
    go = 1;
    DWORD start = GetTickCount();
    volatile unsigned long long spin = 0;
    while (!done && GetTickCount() - start < 5000) spin++;   /* busy: the completion arrives as an interrupt */
    WaitForSingleObject(t, 2000);
    printf("RESULT: survived (main thread alive, %s)\n", done ? "read completed elsewhere" : "timed out");
    fflush(stdout);
    return 0;
}
