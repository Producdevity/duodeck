// FEX's OpenGL pass-through, host side: loaded by FEX as HostThunks{,_32}/libGL-host.so in front of the
// libGL-host.so of Steam's FEX tool, which it loads and hands FEX's calls to.
//
// An x86 game creates its GL context on its own X connection, but with pass-through the host driver does the work
// on a second, host-side connection. When the game asks for a GL version the GPU lacks (Half-Life asks for 4.2
// first, Panfrost has 3.1), Mesa reports GLXBadFBConfig on that host connection. The game's X error handler, which
// would catch it and try a lower version, only sees the game's connection, so Xlib's default handler ends the
// game. Here the context calls run with a handler that catches errors on the host connection and return NULL,
// which is what the game sees from its own driver in the same case.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef void Display;
typedef void *GLXContext;
typedef void *GLXFBConfig;
typedef int (*XErrorHandler)(Display *, void *);
typedef void (*VoidFn)(void);

static VoidFn (*real_get_proc)(const unsigned char *);
static GLXContext (*real_create_attribs)(Display *, GLXFBConfig, GLXContext, int, const int *);
static GLXContext (*real_create_new)(Display *, GLXFBConfig, int, GLXContext, int);
static GLXContext (*real_create)(Display *, void *, GLXContext, int);
static void (*real_destroy)(Display *, GLXContext);
static XErrorHandler (*set_error_handler)(XErrorHandler);
static int (*x_sync)(Display *, int);
static pthread_once_t once = PTHREAD_ONCE_INIT;
static pthread_mutex_t trap_lock = PTHREAD_MUTEX_INITIALIZER;
static int trapped;

static void load(void) {
  void *gl = dlopen("libGL.so.1", RTLD_NOW | RTLD_GLOBAL);
  void *x11 = dlopen("libX11.so.6", RTLD_NOW | RTLD_GLOBAL);
  if (!gl || !x11) return;
  real_get_proc = (VoidFn(*)(const unsigned char *))dlsym(gl, "glXGetProcAddressARB");
  real_create_new = (GLXContext(*)(Display *, GLXFBConfig, int, GLXContext, int))dlsym(gl, "glXCreateNewContext");
  real_create = (GLXContext(*)(Display *, void *, GLXContext, int))dlsym(gl, "glXCreateContext");
  real_destroy = (void (*)(Display *, GLXContext))dlsym(gl, "glXDestroyContext");
  set_error_handler = (XErrorHandler(*)(XErrorHandler))dlsym(x11, "XSetErrorHandler");
  x_sync = (int (*)(Display *, int))dlsym(x11, "XSync");
  if (real_get_proc)
    real_create_attribs = (GLXContext(*)(Display *, GLXFBConfig, GLXContext, int, const int *))real_get_proc(
        (const unsigned char *)"glXCreateContextAttribsARB");
}

static int on_error(Display *dpy, void *event) {
  (void)dpy;
  (void)event;
  trapped = 1;
  return 0;
}

// Runs one context call with X errors on the host connection caught; a failed call returns NULL
#define TRAPPED(dpy, call)                                   \
  do {                                                       \
    GLXContext ctx = NULL;                                   \
    pthread_mutex_lock(&trap_lock);                          \
    trapped = 0;                                             \
    XErrorHandler old = set_error_handler(on_error);         \
    ctx = call;                                              \
    x_sync(dpy, 0);                                          \
    set_error_handler(old);                                  \
    if (trapped && ctx) {                                    \
      real_destroy(dpy, ctx);                                \
      ctx = NULL;                                            \
    }                                                        \
    pthread_mutex_unlock(&trap_lock);                        \
    return ctx;                                              \
  } while (0)

GLXContext glXCreateContextAttribsARB(Display *dpy, GLXFBConfig config, GLXContext share, int direct, const int *attribs) {
  pthread_once(&once, load);
  if (!real_create_attribs) return NULL;
  TRAPPED(dpy, real_create_attribs(dpy, config, share, direct, attribs));
}

GLXContext glXCreateNewContext(Display *dpy, GLXFBConfig config, int type, GLXContext share, int direct) {
  pthread_once(&once, load);
  if (!real_create_new) return NULL;
  TRAPPED(dpy, real_create_new(dpy, config, type, share, direct));
}

GLXContext glXCreateContext(Display *dpy, void *visual, GLXContext share, int direct) {
  pthread_once(&once, load);
  if (!real_create) return NULL;
  TRAPPED(dpy, real_create(dpy, visual, share, direct));
}

static VoidFn get_proc(const unsigned char *name) {
  pthread_once(&once, load);
  if (!real_get_proc) return NULL;
  if (!strcmp((const char *)name, "glXCreateContextAttribsARB")) return (VoidFn)glXCreateContextAttribsARB;
  if (!strcmp((const char *)name, "glXCreateNewContext")) return (VoidFn)glXCreateNewContext;
  if (!strcmp((const char *)name, "glXCreateContext")) return (VoidFn)glXCreateContext;
  return real_get_proc(name);
}

VoidFn glXGetProcAddress(const unsigned char *name) { return get_proc(name); }
VoidFn glXGetProcAddressARB(const unsigned char *name) { return get_proc(name); }

// The real thunk library and the GL it opens look these symbols up globally; FEX opens this file RTLD_LOCAL
__attribute__((constructor)) static void make_global(void) {
  Dl_info self;
  if (dladdr((void *)make_global, &self) && self.dli_fname)
    dlopen(self.dli_fname, RTLD_NOW | RTLD_NOLOAD | RTLD_GLOBAL);
}

// FEX loads this file from <dir>/... for 64-bit games and <dir>_32/... for 32-bit ones; the real library is in the
// matching folder beside the FEX binary: ../lib/aarch64-linux-gnu/fex-emu/HostThunks{,_32}
void *fexthunks_exports_libGL(void) {
  Dl_info self;
  char exe[PATH_MAX], real[PATH_MAX * 2];
  ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
  if (n <= 0 || !dladdr((void *)fexthunks_exports_libGL, &self) || !self.dli_fname) return NULL;
  exe[n] = 0;
  char *bin = strrchr(exe, '/');
  const char *slash = strrchr(self.dli_fname, '/');
  if (!bin || !slash) return NULL;
  *bin = 0;
  const char *suffix = slash - self.dli_fname >= 3 && !strncmp(slash - 3, "_32", 3) ? "_32" : "";
  snprintf(real, sizeof real, "%s/../lib/aarch64-linux-gnu/fex-emu/HostThunks%s/libGL-host.so", exe, suffix);
  void *lib = dlopen(real, RTLD_NOW | RTLD_LOCAL);
  void *(*init)(void) = lib ? (void *(*)(void))dlsym(lib, "fexthunks_exports_libGL") : NULL;
  if (!init) {
    fprintf(stderr, "fex-gl-host: %s: %s\n", real, dlerror());
    return NULL;
  }
  return init();
}
