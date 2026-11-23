/* Cost of one ntdll system call, one cheap OpenGL call and one buffer map + unmap, to compare 32- and 64-bit
 * programs in the same engine. The map is the kind WineD3D makes for dynamic buffers: a whole-buffer
 * glMapBufferRange with write | flush explicit | unsynchronized. */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>

typedef LONG (WINAPI *qpc_t)(LARGE_INTEGER *, LARGE_INTEGER *);
typedef void (APIENTRY *genbuf_t)(GLsizei, GLuint *);
typedef void (APIENTRY *bindbuf_t)(GLenum, GLuint);
typedef void (APIENTRY *bufdata_t)(GLenum, ptrdiff_t, const void *, GLenum);
typedef void *(APIENTRY *maprange_t)(GLenum, ptrdiff_t, ptrdiff_t, GLbitfield);
typedef void (APIENTRY *flush_t)(GLenum, ptrdiff_t, ptrdiff_t);
typedef GLboolean (APIENTRY *unmap_t)(GLenum);
typedef HGLRC (WINAPI *ccattr_t)(HDC, HGLRC, const int *);

static double now(void)
{
    LARGE_INTEGER c, f;
    QueryPerformanceCounter(&c);
    QueryPerformanceFrequency(&f);
    return (double)c.QuadPart / f.QuadPart;
}

static LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    const char *b = sizeof(void *) == 4 ? "32" : "64";
    qpc_t NtQPC = (qpc_t)GetProcAddress(GetModuleHandleA("ntdll"), "NtQueryPerformanceCounter");
    LARGE_INTEGER c;
    int n = 1000000;
    double t = now();
    for (int i = 0; i < n; i++) NtQPC(&c, NULL);
    printf("%s-bit system call (NtQueryPerformanceCounter): %.3f us\n", b, (now() - t) * 1e6 / n);

    WNDCLASSA wc = {0};
    wc.lpfnWndProc = wp; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "cc";
    RegisterClassA(&wc);
    HWND hw = CreateWindowA("cc", "cc", WS_OVERLAPPEDWINDOW, 0, 0, 64, 64, 0, 0, wc.hInstance, 0);
    HDC dc = GetDC(hw);
    PIXELFORMATDESCRIPTOR pfd = { sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 32 };
    SetPixelFormat(dc, ChoosePixelFormat(dc, &pfd), &pfd);
    HGLRC rc = wglCreateContext(dc);
    wglMakeCurrent(dc, rc);
    ccattr_t cca = (ccattr_t)wglGetProcAddress("wglCreateContextAttribsARB");
    int attr[] = { 0x2091, 3, 0x2092, 2, 0x2094, 2, 0x9126, 1, 0 }; /* 3.2 core, forward compatible */
    HGLRC core = cca ? cca(dc, 0, attr) : 0;
    if (!core || !wglMakeCurrent(dc, core)) { printf("%s-bit: no core context\n", b); return 1; }
    printf("%s-bit OpenGL: %s\n", b, (const char *)glGetString(GL_VERSION));

    n = 1000000;
    t = now();
    for (int i = 0; i < n; i++) glGetError();
    printf("%s-bit OpenGL call (glGetError): %.3f us\n", b, (now() - t) * 1e6 / n);

    genbuf_t gen = (genbuf_t)wglGetProcAddress("glGenBuffers");
    bindbuf_t bind = (bindbuf_t)wglGetProcAddress("glBindBuffer");
    bufdata_t data = (bufdata_t)wglGetProcAddress("glBufferData");
    maprange_t mapr = (maprange_t)wglGetProcAddress("glMapBufferRange");
    flush_t flush = (flush_t)wglGetProcAddress("glFlushMappedBufferRange");
    unmap_t unmap = (unmap_t)wglGetProcAddress("glUnmapBuffer");
    if (!gen || !bind || !data || !mapr || !flush || !unmap) { printf("%s-bit: buffer functions missing\n", b); return 1; }
    GLuint buf;
    const int size = 4096 * 80;
    gen(1, &buf);
    bind(0x8892, buf);
    data(0x8892, size, NULL, 0x88E8 /* DYNAMIC_DRAW */);
    n = 200000;
    t = now();
    for (int i = 0; i < n; i++)
    {
        unsigned char *p = mapr(0x8892, 0, size, 0x0002 | 0x0010 | 0x0020 /* WRITE | FLUSH_EXPLICIT | UNSYNCHRONIZED */);
        if (!p) { printf("%s-bit: map failed\n", b); return 1; }
        p[(i % 4096) * 80] = (unsigned char)i;
        flush(0x8892, (i % 4096) * 80, 80);
        unmap(0x8892);
    }
    printf("%s-bit whole-buffer map + unmap (unsynchronized): %.3f us\n", b, (now() - t) * 1e6 / n);
    return 0;
}
