/* OpenGL buffer correctness test. Random operations on a few buffers, mirrored in a copy kept by the test:
 * re-specify (sometimes at a new size), glBufferSubData, glCopyBufferSubData, unsynchronized whole-buffer maps as
 * WineD3D makes them, synchronized range maps, invalidating maps, glMapBuffer, and draws into an off-screen
 * framebuffer that keep the buffers busy on the GPU. Buffers are read back with glGetBufferSubData and compared.
 *
 *   bufstress.exe [operations] [seed]       exit code 0 when nothing differed
 */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NB 6
#define MAXSZ (256 * 1024)
#define AB 0x8892 /* GL_ARRAY_BUFFER */
#define CR 0x8F36 /* GL_COPY_READ_BUFFER */
#define CW 0x8F37 /* GL_COPY_WRITE_BUFFER */

typedef ptrdiff_t gsp;
static void (APIENTRY *glGenBuffers)(GLsizei, GLuint *);
static void (APIENTRY *glBindBuffer)(GLenum, GLuint);
static void (APIENTRY *glBufferData)(GLenum, gsp, const void *, GLenum);
static void (APIENTRY *glBufferSubData)(GLenum, gsp, gsp, const void *);
static void (APIENTRY *glGetBufferSubData)(GLenum, gsp, gsp, void *);
static void *(APIENTRY *glMapBufferRange)(GLenum, gsp, gsp, GLbitfield);
static void *(APIENTRY *glMapBuffer)(GLenum, GLenum);
static GLboolean (APIENTRY *glUnmapBuffer)(GLenum);
static void (APIENTRY *glFlushMappedBufferRange)(GLenum, gsp, gsp);
static void (APIENTRY *glCopyBufferSubData)(GLenum, GLenum, gsp, gsp, gsp);
static void (APIENTRY *glGenVertexArrays)(GLsizei, GLuint *);
static void (APIENTRY *glBindVertexArray)(GLuint);
static void (APIENTRY *glVertexAttribPointer)(GLuint, GLint, GLenum, GLboolean, GLsizei, const void *);
static void (APIENTRY *glEnableVertexAttribArray)(GLuint);
static GLuint (APIENTRY *glCreateShader)(GLenum);
static void (APIENTRY *glShaderSource)(GLuint, GLsizei, const char *const *, const GLint *);
static void (APIENTRY *glCompileShader)(GLuint);
static GLuint (APIENTRY *glCreateProgram)(void);
static void (APIENTRY *glAttachShader)(GLuint, GLuint);
static void (APIENTRY *glLinkProgram)(GLuint);
static void (APIENTRY *glUseProgram)(GLuint);
static void (APIENTRY *glGenFramebuffers)(GLsizei, GLuint *);
static void (APIENTRY *glBindFramebuffer)(GLenum, GLuint);
static void (APIENTRY *glGenRenderbuffers)(GLsizei, GLuint *);
static void (APIENTRY *glBindRenderbuffer)(GLenum, GLuint);
static void (APIENTRY *glRenderbufferStorage)(GLenum, GLenum, GLsizei, GLsizei);
static void (APIENTRY *glFramebufferRenderbuffer)(GLenum, GLenum, GLenum, GLuint);
static GLenum (APIENTRY *glCheckFramebufferStatus)(GLenum);
typedef HGLRC (WINAPI *ccattr_t)(HDC, HGLRC, const int *);

static unsigned rs = 12345;
static unsigned rnd(void) { rs = rs * 1103515245u + 12345u; return rs >> 8; }

static LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    int ops = argc > 1 ? atoi(argv[1]) : 20000;
    if (argc > 2) rs = (unsigned)atoi(argv[2]);
    const char *b = sizeof(void *) == 4 ? "32" : "64";

    WNDCLASSA wc = {0};
    wc.lpfnWndProc = wp; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "bs";
    RegisterClassA(&wc);
    HWND hw = CreateWindowA("bs", "bs", WS_OVERLAPPEDWINDOW, 0, 0, 256, 256, 0, 0, wc.hInstance, 0);
    HDC dc = GetDC(hw);
    PIXELFORMATDESCRIPTOR pfd = { sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 32 };
    SetPixelFormat(dc, ChoosePixelFormat(dc, &pfd), &pfd);
    HGLRC rc = wglCreateContext(dc);
    wglMakeCurrent(dc, rc);
    ccattr_t cca = (ccattr_t)wglGetProcAddress("wglCreateContextAttribsARB");
    int attr[] = { 0x2091, 3, 0x2092, 2, 0x2094, 2, 0x9126, 1, 0 };
    HGLRC core = cca ? cca(dc, 0, attr) : 0;
    if (!core || !wglMakeCurrent(dc, core)) { printf("%s-bit: no core context\n", b); return 1; }

#define L(n) if (!(*(void **)&n = (void *)wglGetProcAddress(#n))) { printf("missing %s\n", #n); return 1; }
    L(glGenBuffers) L(glBindBuffer) L(glBufferData) L(glBufferSubData) L(glGetBufferSubData) L(glMapBufferRange)
    L(glMapBuffer) L(glUnmapBuffer) L(glFlushMappedBufferRange) L(glCopyBufferSubData) L(glGenVertexArrays)
    L(glBindVertexArray) L(glVertexAttribPointer) L(glEnableVertexAttribArray) L(glCreateShader) L(glShaderSource)
    L(glCompileShader) L(glCreateProgram) L(glAttachShader) L(glLinkProgram) L(glUseProgram) L(glGenFramebuffers)
    L(glBindFramebuffer) L(glGenRenderbuffers) L(glBindRenderbuffer) L(glRenderbufferStorage)
    L(glFramebufferRenderbuffer) L(glCheckFramebufferStatus)

    GLuint fbo, rbo;
    glGenFramebuffers(1, &fbo); glBindFramebuffer(0x8D40, fbo);
    glGenRenderbuffers(1, &rbo); glBindRenderbuffer(0x8D41, rbo);
    glRenderbufferStorage(0x8D41, 0x8058 /* RGBA8 */, 1024, 1024);
    glFramebufferRenderbuffer(0x8D40, 0x8CE0, 0x8D41, rbo);
    if (glCheckFramebufferStatus(0x8D40) != 0x8CD5) { printf("%s-bit: framebuffer incomplete\n", b); return 1; }
    glViewport(0, 0, 1024, 1024);

    const char *vs = "#version 150\nin float a; void main(){ gl_Position = vec4(fract(a), 0.0, 0.0, 1.0); gl_PointSize = 1.0; }";
    const char *fs = "#version 150\nout vec4 c; void main(){ c = vec4(1.0); }";
    GLuint v = glCreateShader(0x8B31), f = glCreateShader(0x8B30), p = glCreateProgram();
    glShaderSource(v, 1, &vs, 0); glCompileShader(v);
    glShaderSource(f, 1, &fs, 0); glCompileShader(f);
    glAttachShader(p, v); glAttachShader(p, f); glLinkProgram(p); glUseProgram(p);
    GLuint vao;
    glGenVertexArrays(1, &vao); glBindVertexArray(vao); glEnableVertexAttribArray(0);

    GLuint buf[NB];
    int size[NB];
    unsigned char *shadow[NB], *tmp = malloc(MAXSZ);
    glGenBuffers(NB, buf);
    for (int i = 0; i < NB; i++)
    {
        size[i] = 4096 * (1 + rnd() % 64);
        shadow[i] = calloc(1, MAXSZ);
        glBindBuffer(AB, buf[i]);
        glBufferData(AB, size[i], shadow[i], 0x88E8);
    }

    int bad = 0, checks = 0, count[10] = {0};
    for (int n = 0; n < ops && bad < 5; n++)
    {
        int i = rnd() % NB, op = rnd() % 10, sz = size[i];
        int off = (rnd() % sz) & ~3, len = 4 + ((rnd() % (sz - off)) & ~3);
        unsigned char val = (unsigned char)rnd();
        if (off + len > sz) len = sz - off;
        glBindBuffer(AB, buf[i]);
        count[op]++;
        switch (op)
        {
        case 0: /* re-specify, sometimes at a new size */
            if (rnd() % 2) size[i] = sz = 4096 * (1 + rnd() % 64);
            memset(shadow[i], val, sz);
            glBufferData(AB, sz, shadow[i], 0x88E8);
            break;
        case 1:
            memset(shadow[i] + off, val, len);
            memset(tmp, val, len);
            glBufferSubData(AB, off, len, tmp);
            break;
        case 2:
        {
            int j = rnd() % NB, so, sl;
            if (j == i) break;
            so = (rnd() % size[j]) & ~3;
            sl = len;
            if (so + sl > size[j]) sl = size[j] - so;
            if (off + sl > sz) sl = sz - off;
            glBindBuffer(CR, buf[j]);
            glBindBuffer(CW, buf[i]);
            glCopyBufferSubData(CR, CW, so, off, sl);
            memmove(shadow[i] + off, shadow[j] + so, sl);
            break;
        }
        case 3: case 4: case 5: /* unsynchronized whole-buffer map, as WineD3D makes them: write a range, flush it */
        {
            unsigned char *m = glMapBufferRange(AB, 0, sz, 0x2 | 0x10 | 0x20);
            if (!m) { printf("%s-bit: map failed\n", b); bad++; break; }
            memset(m + off, val, len);
            memset(shadow[i] + off, val, len);
            glFlushMappedBufferRange(AB, off, len);
            glUnmapBuffer(AB);
            break;
        }
        case 6: /* synchronized range map */
        {
            unsigned char *m = glMapBufferRange(AB, off, len, 0x2);
            if (m) { memset(m, val, len); memset(shadow[i] + off, val, len); glUnmapBuffer(AB); }
            break;
        }
        case 7: /* invalidating map: the old contents are gone */
        {
            unsigned char *m = glMapBufferRange(AB, 0, sz, 0x2 | 0x8);
            if (m) { memset(m, val, sz); memset(shadow[i], val, sz); glUnmapBuffer(AB); }
            break;
        }
        case 8:
        {
            unsigned char *m = glMapBuffer(AB, 0x88B9 /* WRITE_ONLY */);
            if (m) { memset(m + off, val, len); memset(shadow[i] + off, val, len); glUnmapBuffer(AB); }
            break;
        }
        case 9: /* keep the GPU busy with this buffer */
            glVertexAttribPointer(0, 1, 0x1406 /* FLOAT */, 0, 0, 0);
            glDrawArrays(GL_POINTS, 0, sz / 4);
            glFlush();
            break;
        }
        if (n % 7 == 0 || op == 0)
        {
            int k = rnd() % NB;
            glBindBuffer(AB, buf[k]);
            glGetBufferSubData(AB, 0, size[k], tmp);
            checks++;
            if (memcmp(tmp, shadow[k], size[k]))
            {
                int x = 0;
                while (tmp[x] == shadow[k][x]) x++;
                printf("%s-bit: MISMATCH in buffer %d at byte %d after operation %d (kind %d)\n", b, k, x, n, op);
                bad++;
                memcpy(shadow[k], tmp, size[k]);
            }
        }
    }
    for (int k = 0; k < NB; k++)
    {
        glBindBuffer(AB, buf[k]);
        glGetBufferSubData(AB, 0, size[k], tmp);
        checks++;
        if (memcmp(tmp, shadow[k], size[k])) { printf("%s-bit: MISMATCH in buffer %d at the end\n", b, k); bad++; }
    }
    printf("%s-bit: %d operations (re-specify %d, sub-data %d, copy %d, unsynchronized maps %d, synchronized %d, "
           "invalidating %d, glMapBuffer %d, draws %d), %d read-backs, %d mismatches, GL error %#x\n",
           b, ops, count[0], count[1], count[2], count[3] + count[4] + count[5], count[6], count[7], count[8],
           count[9], checks, bad, glGetError());
    return bad != 0;
}
