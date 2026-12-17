/* Alloy test fixture: a program that links to d3d11.dll and vulkan-1.dll. */
#include <windows.h>
__declspec(dllimport) long __stdcall D3D11CreateDevice(void*,int,void*,unsigned,void*,unsigned,unsigned,void**,void*,void**);
__declspec(dllimport) int __stdcall vkEnumerateInstanceVersion(unsigned *v);
int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) { unsigned v; vkEnumerateInstanceVersion(&v); return (int)D3D11CreateDevice(0,0,0,0,0,0,7,0,0,0); }
