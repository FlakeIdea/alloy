/* A console program started without a terminal must be able to set its title and code pages, as on Windows, where it
 * always has a console (Absolum: .NET's Console.Title threw "Invalid access" and the game stopped). Prints to a file
 * beside itself too, since it may have no console to print to. */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    BOOL title = SetConsoleTitleW(L"Alloy console test");
    DWORD title_error = GetLastError();
    BOOL in_cp = SetConsoleCP(65001), out_cp = SetConsoleOutputCP(65001);
    char line[200];
    snprintf(line, sizeof(line), "SetConsoleTitleW %d (error %lu) SetConsoleCP %d SetConsoleOutputCP %d\nRESULT: %s\n",
             title, title ? 0 : title_error, in_cp, out_cp, title && in_cp && out_cp ? "PASS" : "FAIL");
    fputs(line, stdout); fflush(stdout);
    DWORD written; HANDLE err = GetStdHandle(STD_ERROR_HANDLE);
    if (err && err != INVALID_HANDLE_VALUE) WriteFile(err, line, (DWORD)strlen(line), &written, NULL);
    return title && in_cp && out_cp ? 0 : 1;
}
