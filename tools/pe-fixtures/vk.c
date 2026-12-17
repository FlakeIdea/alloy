/* Alloy test fixture: a program that links to vulkan-1.dll only (like DOOM Eternal's). */
#include <windows.h>
__declspec(dllimport) int __stdcall vkEnumerateInstanceVersion(unsigned *v);
static const char *message = "Vulkan";
int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) { unsigned v; MessageBoxA(0, message, "x", 0); return vkEnumerateInstanceVersion(&v); }
