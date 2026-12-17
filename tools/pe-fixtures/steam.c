/* Alloy test fixture: a program that links to steam_api64.dll, like a Steam game copied out of its library. */
#include <windows.h>
__declspec(dllimport) int SteamAPI_Init(void);
int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) { return SteamAPI_Init(); }
