// Bunker Era - 64k intro.
// No C runtime: custom entry point, only system DLL imports.
//
// Frame = three passes, mirrored by the three.js preview:
//   1. scene.glsl            -> HDR texture (full size)
//   2. post.glsl, iPass 0    -> bright-pass texture (half size, mipmapped)
//   3. post.glsl, iPass 1    -> window (scene + bloom, tone mapped)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <GL/gl.h>
#include <intrin.h>

// Resource ids of the shader sources (see app.rc).
#define IDR_SCENE 2
#define IDR_POST  3

static const char kVertexShader[]   = "#version 130\nvoid main(){gl_Position=gl_Vertex;}\n";
static const char kFragmentHeader[] = "#version 130\n";

#define GL_CLAMP_TO_EDGE      0x812F
#define GL_TEXTURE0           0x84C0
#define GL_RGBA16F            0x881A
#define GL_FRAGMENT_SHADER    0x8B30
#define GL_VERTEX_SHADER      0x8B31
#define GL_COMPILE_STATUS     0x8B81
#define GL_LINK_STATUS        0x8B82
#define GL_COLOR_ATTACHMENT0  0x8CE0
#define GL_FRAMEBUFFER        0x8D40

// Required by the compiler when floating point is used without the CRT.
int _fltused = 0;

// Ask hybrid-graphics laptops for the discrete GPU.
__declspec(dllexport) DWORD NvOptimusEnablement = 1;
__declspec(dllexport) int AmdPowerXpressRequestHighPerformance = 1;

// The compiler may emit memset calls for struct initialisation.
#pragma function(memset)
void *memset(void *dst, int c, size_t n)
{
    __stosb((unsigned char *)dst, (unsigned char)c, n);
    return dst;
}

typedef GLuint (APIENTRY *PFN_CreateShader)(GLenum);
typedef void   (APIENTRY *PFN_ShaderSource)(GLuint, GLsizei, const char *const *, const GLint *);
typedef void   (APIENTRY *PFN_CompileShader)(GLuint);
typedef void   (APIENTRY *PFN_GetShaderiv)(GLuint, GLenum, GLint *);
typedef void   (APIENTRY *PFN_GetShaderInfoLog)(GLuint, GLsizei, GLsizei *, char *);
typedef GLuint (APIENTRY *PFN_CreateProgram)(void);
typedef void   (APIENTRY *PFN_AttachShader)(GLuint, GLuint);
typedef void   (APIENTRY *PFN_LinkProgram)(GLuint);
typedef void   (APIENTRY *PFN_GetProgramiv)(GLuint, GLenum, GLint *);
typedef void   (APIENTRY *PFN_GetProgramInfoLog)(GLuint, GLsizei, GLsizei *, char *);
typedef void   (APIENTRY *PFN_UseProgram)(GLuint);
typedef GLint  (APIENTRY *PFN_GetUniformLocation)(GLuint, const char *);
typedef void   (APIENTRY *PFN_Uniform1f)(GLint, GLfloat);
typedef void   (APIENTRY *PFN_Uniform2f)(GLint, GLfloat, GLfloat);
typedef void   (APIENTRY *PFN_Uniform1i)(GLint, GLint);
typedef void   (APIENTRY *PFN_ActiveTexture)(GLenum);
typedef void   (APIENTRY *PFN_GenFramebuffers)(GLsizei, GLuint *);
typedef void   (APIENTRY *PFN_BindFramebuffer)(GLenum, GLuint);
typedef void   (APIENTRY *PFN_FramebufferTexture2D)(GLenum, GLenum, GLenum, GLuint, GLint);
typedef void   (APIENTRY *PFN_GenerateMipmap)(GLenum);
typedef BOOL   (APIENTRY *PFN_SwapInterval)(int);

static PFN_CreateShader         glCreateShader;
static PFN_ShaderSource         glShaderSource;
static PFN_CompileShader        glCompileShader;
static PFN_GetShaderiv          glGetShaderiv;
static PFN_GetShaderInfoLog     glGetShaderInfoLog;
static PFN_CreateProgram        glCreateProgram;
static PFN_AttachShader         glAttachShader;
static PFN_LinkProgram          glLinkProgram;
static PFN_GetProgramiv         glGetProgramiv;
static PFN_GetProgramInfoLog    glGetProgramInfoLog;
static PFN_UseProgram           glUseProgram;
static PFN_GetUniformLocation   glGetUniformLocation;
static PFN_Uniform1f            glUniform1f;
static PFN_Uniform2f            glUniform2f;
static PFN_Uniform1i            glUniform1i;
static PFN_ActiveTexture        glActiveTexture;
static PFN_GenFramebuffers      glGenFramebuffers;
static PFN_BindFramebuffer      glBindFramebuffer;
static PFN_FramebufferTexture2D glFramebufferTexture2D;
static PFN_GenerateMipmap       glGenerateMipmap;

static const char kTitle[] = "Bunker Era";
static int  g_width  = 1280;
static int  g_height = 720;
static char g_log[4096];

static void Fatal(const char *msg)
{
    MessageBoxA(0, msg, kTitle, MB_OK | MB_ICONERROR);
    ExitProcess(1);
}

static void *GlProc(const char *name)
{
    void *p = (void *)wglGetProcAddress(name);
    if (!p)
        Fatal("This program needs an OpenGL 3.0 capable graphics driver.");
    return p;
}

// Compiles a shader from `header` (NUL-terminated) followed by `body` (bodyLen bytes).
static GLuint CompileShader(GLenum type, const char *header, const char *body, GLint bodyLen)
{
    GLint ok = 0;
    GLuint s = glCreateShader(type);
    const char *parts[2];
    GLint lens[2];
    parts[0] = header; lens[0] = -1;
    parts[1] = body;   lens[1] = bodyLen;
    glShaderSource(s, 2, parts, lens);
    glCompileShader(s);
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        glGetShaderInfoLog(s, sizeof(g_log) - 1, 0, g_log);
        Fatal(g_log);
    }
    return s;
}

// Builds a program whose fragment shader source is the given RCDATA resource.
static GLuint LoadProgram(HINSTANCE inst, int resourceId)
{
    GLint ok = 0;
    GLuint prog;
    HRSRC res = FindResourceA(inst, MAKEINTRESOURCEA(resourceId), (LPCSTR)RT_RCDATA);
    if (!res)
        Fatal("Shader resource missing.");

    prog = glCreateProgram();
    glAttachShader(prog, CompileShader(GL_VERTEX_SHADER, kVertexShader, "", 0));
    glAttachShader(prog, CompileShader(GL_FRAGMENT_SHADER, kFragmentHeader,
                                       (const char *)LockResource(LoadResource(inst, res)),
                                       (GLint)SizeofResource(inst, res)));
    glLinkProgram(prog);
    glGetProgramiv(prog, GL_LINK_STATUS, &ok);
    if (!ok) {
        glGetProgramInfoLog(prog, sizeof(g_log) - 1, 0, g_log);
        Fatal(g_log);
    }
    return prog;
}

// (Re)allocates a half-float texture; the framebuffer attachment follows it.
static void AllocTarget(GLuint tex, int w, int h, GLint minFilter)
{
    glBindTexture(GL_TEXTURE_2D, tex);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA16F, w, h, 0, GL_RGBA, GL_FLOAT, 0);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, minFilter);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
}

// Keyboard-controlled state, read by the frame loop.
static int g_overlay = 1;     // F1: on-screen statistics
static int g_vsync = 1;       // F2: wait for the display refresh
static int g_vsyncDirty;
static int g_scaleIndex;      // F3: scene render scale, see kScales
static int g_paused;          // Space
static int g_seek;            // Left/Right: seconds to jump, applied next frame
static int g_restart;         // Home
static const int kScales[] = { 100, 75, 50 };
static const char kHelp[] =
    "F1 stats  F2 vsync  F3 scale  F11 fullscreen  Space pause  Left/Right seek  Home restart  Esc quit";

static WINDOWPLACEMENT g_windowed = { sizeof(WINDOWPLACEMENT) };

// Switches between a normal window and a borderless window covering the monitor.
static void ToggleFullscreen(HWND hwnd)
{
    DWORD style = (DWORD)GetWindowLongA(hwnd, GWL_STYLE);
    if (style & WS_OVERLAPPEDWINDOW) {
        MONITORINFO mi;
        mi.cbSize = sizeof(mi);
        if (GetWindowPlacement(hwnd, &g_windowed) &&
            GetMonitorInfoA(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
            SetWindowLongA(hwnd, GWL_STYLE, (LONG)(style & ~WS_OVERLAPPEDWINDOW));
            SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                         mi.rcMonitor.right - mi.rcMonitor.left,
                         mi.rcMonitor.bottom - mi.rcMonitor.top,
                         SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
            ShowCursor(FALSE);
        }
    } else {
        SetWindowLongA(hwnd, GWL_STYLE, (LONG)(style | WS_OVERLAPPEDWINDOW));
        SetWindowPlacement(hwnd, &g_windowed);
        SetWindowPos(hwnd, 0, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
        ShowCursor(TRUE);
    }
}

static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg) {
    case WM_SIZE:
        g_width  = LOWORD(lp);
        g_height = HIWORD(lp);
        return 0;
    case WM_SYSKEYDOWN:
        // Alt+Enter
        if (wp == VK_RETURN) {
            ToggleFullscreen(hwnd);
            return 0;
        }
        break;
    case WM_KEYDOWN:
        switch (wp) {
        case VK_ESCAPE: PostQuitMessage(0); break;
        case VK_F11:    ToggleFullscreen(hwnd); break;
        case VK_F1:     g_overlay = !g_overlay; break;
        case VK_F2:     g_vsync = !g_vsync; g_vsyncDirty = 1; break;
        case VK_F3:     g_scaleIndex = (g_scaleIndex + 1) % 3; break;
        case VK_SPACE:  g_paused = !g_paused; break;
        case VK_LEFT:   g_seek -= 5; break;
        case VK_RIGHT:  g_seek += 5; break;
        case VK_HOME:   g_restart = 1; break;
        }
        return 0;
    case WM_CLOSE:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

void entry(void)
{
    static WNDCLASSA wc;
    static const PIXELFORMATDESCRIPTOR pfd = {
        sizeof(PIXELFORMATDESCRIPTOR), 1,
        PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER,
        PFD_TYPE_RGBA, 32
    };
    RECT rc = { 0, 0, 1280, 720 };
    HINSTANCE inst = GetModuleHandleA(0);
    HWND hwnd;
    HDC dc;
    HGLRC glrc;
    GLuint sceneProg, postProg;
    GLuint tex[2], fbo[2];          // 0 = scene, 1 = bright pass
    GLint sceneRes, sceneTime, postRes, postPass;
    int targetW = 0, targetH = 0;   // size the textures were allocated for
    int i;
    PFN_SwapInterval swapInterval;
    LARGE_INTEGER freq, prev, now;
    double tour = 0.0;              // position in the tour, seconds
    LONGLONG statTicks = 0;         // time and frames since the last statistics update
    int statFrames = 0;
    static char text[256];
    MSG msg;

    wc.style         = CS_OWNDC;
    wc.lpfnWndProc   = WndProc;
    wc.hInstance     = inst;
    wc.hCursor       = LoadCursorA(0, (LPCSTR)IDC_ARROW);
    wc.lpszClassName = kTitle;
    RegisterClassA(&wc);

    AdjustWindowRect(&rc, WS_OVERLAPPEDWINDOW, FALSE);
    hwnd = CreateWindowExA(0, kTitle, kTitle, WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                           CW_USEDEFAULT, CW_USEDEFAULT,
                           rc.right - rc.left, rc.bottom - rc.top,
                           0, 0, inst, 0);
    if (!hwnd)
        Fatal("Could not create window.");

    dc = GetDC(hwnd);
    if (!SetPixelFormat(dc, ChoosePixelFormat(dc, &pfd), &pfd))
        Fatal("Could not set pixel format.");
    glrc = wglCreateContext(dc);
    if (!glrc || !wglMakeCurrent(dc, glrc))
        Fatal("Could not create OpenGL context.");

    glCreateShader         = (PFN_CreateShader)GlProc("glCreateShader");
    glShaderSource         = (PFN_ShaderSource)GlProc("glShaderSource");
    glCompileShader        = (PFN_CompileShader)GlProc("glCompileShader");
    glGetShaderiv          = (PFN_GetShaderiv)GlProc("glGetShaderiv");
    glGetShaderInfoLog     = (PFN_GetShaderInfoLog)GlProc("glGetShaderInfoLog");
    glCreateProgram        = (PFN_CreateProgram)GlProc("glCreateProgram");
    glAttachShader         = (PFN_AttachShader)GlProc("glAttachShader");
    glLinkProgram          = (PFN_LinkProgram)GlProc("glLinkProgram");
    glGetProgramiv         = (PFN_GetProgramiv)GlProc("glGetProgramiv");
    glGetProgramInfoLog    = (PFN_GetProgramInfoLog)GlProc("glGetProgramInfoLog");
    glUseProgram           = (PFN_UseProgram)GlProc("glUseProgram");
    glGetUniformLocation   = (PFN_GetUniformLocation)GlProc("glGetUniformLocation");
    glUniform1f            = (PFN_Uniform1f)GlProc("glUniform1f");
    glUniform2f            = (PFN_Uniform2f)GlProc("glUniform2f");
    glUniform1i            = (PFN_Uniform1i)GlProc("glUniform1i");
    glActiveTexture        = (PFN_ActiveTexture)GlProc("glActiveTexture");
    glGenFramebuffers      = (PFN_GenFramebuffers)GlProc("glGenFramebuffers");
    glBindFramebuffer      = (PFN_BindFramebuffer)GlProc("glBindFramebuffer");
    glFramebufferTexture2D = (PFN_FramebufferTexture2D)GlProc("glFramebufferTexture2D");
    glGenerateMipmap       = (PFN_GenerateMipmap)GlProc("glGenerateMipmap");

    // Vsync is optional; ignore if the extension is missing.
    swapInterval = (PFN_SwapInterval)wglGetProcAddress("wglSwapIntervalEXT");
    if (swapInterval)
        swapInterval(1);

    sceneProg = LoadProgram(inst, IDR_SCENE);
    sceneRes  = glGetUniformLocation(sceneProg, "iResolution");
    sceneTime = glGetUniformLocation(sceneProg, "iTime");

    postProg = LoadProgram(inst, IDR_POST);
    postRes  = glGetUniformLocation(postProg, "iResolution");
    postPass = glGetUniformLocation(postProg, "iPass");
    glUseProgram(postProg);
    glUniform1i(glGetUniformLocation(postProg, "iChannel0"), 0);
    glUniform1i(glGetUniformLocation(postProg, "iChannel1"), 1);

    glGenTextures(2, tex);
    glGenFramebuffers(2, fbo);

    // Bitmap font for the statistics overlay: display lists 1000.. hold
    // characters 32..126.
    SelectObject(dc, GetStockObject(ANSI_FIXED_FONT));
    wglUseFontBitmapsA(dc, 32, 95, 1000);
    glListBase(1000 - 32);

    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&prev);

    for (;;) {
        int w, h, sw, sh, hw, hh;
        LONGLONG ticks;

        while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT)
                ExitProcess(0);
            DispatchMessageA(&msg);
        }
        w = g_width;
        h = g_height;
        if (w < 1 || h < 1) {
            // Minimised: nothing to draw.
            WaitMessage();
            QueryPerformanceCounter(&prev);
            continue;
        }
        // The scene is drawn at sw x sh and stretched to the window by pass 3.
        sw = w * kScales[g_scaleIndex] / 100;
        sh = h * kScales[g_scaleIndex] / 100;
        if (sw < 1) sw = 1;
        if (sh < 1) sh = 1;
        hw = sw / 2 > 0 ? sw / 2 : 1;
        hh = sh / 2 > 0 ? sh / 2 : 1;

        if (sw != targetW || sh != targetH) {
            targetW = sw;
            targetH = sh;
            AllocTarget(tex[0], sw, sh, GL_LINEAR);
            AllocTarget(tex[1], hw, hh, GL_LINEAR_MIPMAP_LINEAR);
            glGenerateMipmap(GL_TEXTURE_2D);
            for (i = 0; i < 2; i++) {
                glBindFramebuffer(GL_FRAMEBUFFER, fbo[i]);
                glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex[i], 0);
            }
        }
        if (g_vsyncDirty) {
            g_vsyncDirty = 0;
            if (swapInterval)
                swapInterval(g_vsync);
        }

        // Advance the tour clock.
        QueryPerformanceCounter(&now);
        ticks = now.QuadPart - prev.QuadPart;
        prev = now;
        if (!g_paused)
            tour += (double)ticks / (double)freq.QuadPart;
        tour += g_seek;
        g_seek = 0;
        if (g_restart || tour < 0.0)
            tour = 0.0;
        g_restart = 0;

        // Statistics, refreshed twice a second.
        statTicks += ticks;
        statFrames++;
        if (statTicks * 2 >= freq.QuadPart) {
            int ms10 = (int)(statTicks * 10000 / (freq.QuadPart * statFrames));
            wsprintfA(text, "%d fps  %d.%d ms  %dx%d (%d%%)  t=%d s%s%s",
                      (int)(statFrames * freq.QuadPart / statTicks), ms10 / 10, ms10 % 10,
                      sw, sh, kScales[g_scaleIndex], (int)tour,
                      g_vsync ? "" : "  vsync off", g_paused ? "  paused" : "");
            statTicks = 0;
            statFrames = 0;
        }

        // Pass 1: scene, linear HDR.
        glBindFramebuffer(GL_FRAMEBUFFER, fbo[0]);
        glViewport(0, 0, sw, sh);
        glUseProgram(sceneProg);
        glUniform2f(sceneRes, (float)sw, (float)sh);
        glUniform1f(sceneTime, (float)tour);
        glRecti(-1, -1, 1, 1);

        // Pass 2: bright pass at half size. Both samplers read the scene, so
        // the texture being drawn to is never bound for reading.
        glBindFramebuffer(GL_FRAMEBUFFER, fbo[1]);
        glViewport(0, 0, hw, hh);
        glUseProgram(postProg);
        glActiveTexture(GL_TEXTURE0 + 1);
        glBindTexture(GL_TEXTURE_2D, tex[0]);
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, tex[0]);
        glUniform1f(postPass, 0.0f);
        glUniform2f(postRes, (float)hw, (float)hh);
        glRecti(-1, -1, 1, 1);

        // Pass 3: composite to the window.
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glViewport(0, 0, w, h);
        glActiveTexture(GL_TEXTURE0 + 1);
        glBindTexture(GL_TEXTURE_2D, tex[1]);
        glGenerateMipmap(GL_TEXTURE_2D);
        glActiveTexture(GL_TEXTURE0);
        glUniform1f(postPass, 1.0f);
        glUniform2f(postRes, (float)w, (float)h);
        glRecti(-1, -1, 1, 1);

        // Statistics overlay, drawn without a shader.
        if (g_overlay) {
            glUseProgram(0);
            glColor3f(1.0f, 1.0f, 1.0f);
            // Two lines, placed in pixels from the top-left corner.
            glRasterPos2f(-1.0f + 16.0f / (float)w, 1.0f - 40.0f / (float)h);
            glCallLists(lstrlenA(text), GL_UNSIGNED_BYTE, text);
            glRasterPos2f(-1.0f + 16.0f / (float)w, 1.0f - 76.0f / (float)h);
            glCallLists(lstrlenA(kHelp), GL_UNSIGNED_BYTE, kHelp);
        }

        SwapBuffers(dc);
    }
}
