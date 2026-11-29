// SPDX-License-Identifier: GPL-3.0-or-later
// duodeck-drastic.so: LD_PRELOAD for DraStic under gamescope. DraStic draws both DS screens into one SDL window;
// this shows the top screen alone in DraStic's window (the main display) and the bottom screen in a second window
// titled "[w2] DraStic", which gamescope puts on the bottom display (--secondary-title in duodeck-session).
// Touches on that window move DraStic's stylus. DraStic's menu stays in its own window.
//
// The approach follows SuperDrastic's libdsflip (MIT, github.com/JorreFog/SuperDrastic): DraStic (r2.5.2.x,
// aarch64) fills each DS screen into its own streaming texture (ARGB8888, 256x192, or 512x384 with hires_3d) with
// SDL_LockTexture/SDL_UnlockTexture and draws both with SDL_RenderCopy; the destination rectangles tell which screen
// is where. Its input loop moves the stylus by the relative motion of SDL mouse events and clamps once per frame,
// so a touch is sent as a move to (0,0), the end of that frame's events, then the move to the touched point.
//
// It also evens out DraStic's pacing. DraStic waits for room in its audio buffer by calling SDL_Delay(0) in a loop,
// and its audio callback asks for 1024 frames (23 ms) at a time, so whenever the buffer is full the frames arrive in
// bursts and the CPU spins. After a stall at start-up the buffer stays full for good, because DraStic then runs
// behind its clock and only the audio can let it go on.
//
// DraStic's 3D threads now and then miss a wake-up at start-up and wait for each other for good (white screens),
// so DraStic's own waits on a condition variable wake up every few milliseconds to check their condition again.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <SDL2/SDL.h>
#include <dlfcn.h>
#include <elf.h>
#include <errno.h>
#include <link.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/auxv.h>
#include <time.h>
#include <unistd.h>

static SDL_Window *(*r_CreateWindow)(const char *, int, int, int, int, Uint32);
static void (*r_SetWindowSize)(SDL_Window *, int, int);
static SDL_Renderer *(*r_CreateRenderer)(SDL_Window *, int, Uint32);
static SDL_Texture *(*r_CreateTexture)(SDL_Renderer *, Uint32, int, int, int);
static void (*r_DestroyTexture)(SDL_Texture *);
static int (*r_LockTexture)(SDL_Texture *, const SDL_Rect *, void **, int *);
static void (*r_UnlockTexture)(SDL_Texture *);
static int (*r_RenderSetLogicalSize)(SDL_Renderer *, int, int);
static void (*r_RenderGetLogicalSize)(SDL_Renderer *, int *, int *);
static int (*r_RenderClear)(SDL_Renderer *);
static int (*r_RenderCopy)(SDL_Renderer *, SDL_Texture *, const SDL_Rect *, const SDL_Rect *);
static void (*r_RenderPresent)(SDL_Renderer *);
static int (*r_PollEvent)(SDL_Event *);

static int debug;
#define LOG(...) fprintf(stderr, "duodeck-drastic: " __VA_ARGS__)

__attribute__((constructor)) static void init(void) {
#define RESOLVE(name) r_##name = dlsym(RTLD_NEXT, "SDL_" #name)
    RESOLVE(CreateWindow);
    RESOLVE(SetWindowSize);
    RESOLVE(CreateRenderer);
    RESOLVE(CreateTexture);
    RESOLVE(DestroyTexture);
    RESOLVE(LockTexture);
    RESOLVE(UnlockTexture);
    RESOLVE(RenderSetLogicalSize);
    RESOLVE(RenderGetLogicalSize);
    RESOLVE(RenderClear);
    RESOLVE(RenderCopy);
    RESOLVE(RenderPresent);
    RESOLVE(PollEvent);
    debug = getenv("DUODECK_DRASTIC_DEBUG") != NULL;
}

// ---------------------------------------------------------------- screens

typedef struct {
    SDL_Texture *tex;
    int w, h;
    void *px;
    int pitch;
} Screen;

static Screen screens[4];
static SDL_Window *win1, *win2;
static SDL_Renderer *ren1, *ren2;
static Uint32 win1_id, win2_id;
static SDL_Texture *tex2;
static int tex2_w, tex2_h;
static SDL_Rect dst2 = {0, 0, 640, 480};
static int win2_w = 640, win2_h = 480;

// the bottom screen's pixels, copied when DraStic unlocks the texture it last drew at the bottom
static uint32_t *shadow;
static SDL_Texture *shadow_of;
static int shadow_w, shadow_h, shadow_new;
static SDL_Texture *last_bottom;

// this frame's screen draws
static SDL_Texture *drawn[2];
static SDL_Rect drawn_dst[2];
static int ndrawn;

// DraStic's logical size, and whether it is set on the renderer (not while the hook draws a game frame)
static int logical_w, logical_h, logical_on = 1;

static Screen *screen_of(SDL_Texture *t) {
    for (int i = 0; i < 4; i++)
        if (t && screens[i].tex == t) return &screens[i];
    return NULL;
}

static void apply_logical(void) {
    if (!logical_on && ren1) {
        r_RenderSetLogicalSize(ren1, logical_w, logical_h);
        logical_on = 1;
    }
}

static SDL_Rect fit_4_3(int w, int h) {
    SDL_Rect r;
    if (w * 3 > h * 4) {
        r.h = h;
        r.w = h * 4 / 3;
    } else {
        r.w = w;
        r.h = w * 3 / 4;
    }
    r.x = (w - r.w) / 2;
    r.y = (h - r.h) / 2;
    return r;
}

static void display_size(int *w, int *h) {
    SDL_DisplayMode mode;
    if (SDL_GetDesktopDisplayMode(0, &mode) == 0 && mode.w > 0 && mode.h > 0) {
        *w = mode.w;
        *h = mode.h;
    }
}

SDL_Window *SDL_CreateWindow(const char *title, int x, int y, int w, int h, Uint32 flags) {
    if (win1) return r_CreateWindow(title, x, y, w, h, flags);
    // DraStic asks for its menu's 800x480; the window takes the display's size instead and shows the top screen
    display_size(&w, &h);
    win1 = r_CreateWindow(title, x, y, w, h, flags);
    win1_id = win1 ? SDL_GetWindowID(win1) : 0;
    LOG("main window %dx%d\n", w, h);
    return win1;
}

void SDL_SetWindowSize(SDL_Window *win, int w, int h) {
    if (win == win1) return;
    r_SetWindowSize(win, w, h);
}

SDL_Renderer *SDL_CreateRenderer(SDL_Window *win, int index, Uint32 flags) {
    SDL_Renderer *r = r_CreateRenderer(win, index, flags);
    if (r && win == win1 && !ren1) {
        ren1 = r;
        SDL_RendererInfo info;
        if (SDL_GetRendererInfo(r, &info) == 0) LOG("main renderer %s, flags %#x\n", info.name, info.flags);
    }
    return r;
}

SDL_Texture *SDL_CreateTexture(SDL_Renderer *r, Uint32 format, int access, int w, int h) {
    SDL_Texture *t = r_CreateTexture(r, format, access, w, h);
    if (t && r == ren1 && format == SDL_PIXELFORMAT_ARGB8888 && access == SDL_TEXTUREACCESS_STREAMING &&
        ((w == 256 && h == 192) || (w == 512 && h == 384))) {
        for (int i = 0; i < 4; i++)
            if (!screens[i].tex) {
                screens[i] = (Screen){t, w, h, NULL, 0};
                SDL_SetTextureScaleMode(t, SDL_ScaleModeLinear);
                break;
            }
    }
    return t;
}

void SDL_DestroyTexture(SDL_Texture *t) {
    Screen *s = screen_of(t);
    if (s) memset(s, 0, sizeof *s);
    if (shadow_of == t) shadow_of = NULL;
    if (last_bottom == t) last_bottom = NULL;
    for (int i = 0; i < ndrawn; i++)
        if (drawn[i] == t) drawn[i] = NULL;
    r_DestroyTexture(t);
}

int SDL_LockTexture(SDL_Texture *t, const SDL_Rect *rect, void **pixels, int *pitch) {
    int rc = r_LockTexture(t, rect, pixels, pitch);
    Screen *s = screen_of(t);
    if (s) {
        s->px = rc == 0 && !rect ? *pixels : NULL;
        s->pitch = *pitch;
    }
    return rc;
}

void SDL_UnlockTexture(SDL_Texture *t) {
    Screen *s = screen_of(t);
    if (s && s->px && (t == last_bottom || !last_bottom)) {
        if (shadow_w != s->w || shadow_h != s->h) {
            free(shadow);
            shadow = malloc((size_t)s->w * s->h * 4);
            shadow_w = shadow ? s->w : 0;
            shadow_h = shadow ? s->h : 0;
        }
        if (shadow) {
            for (int y = 0; y < s->h; y++)
                memcpy(shadow + (size_t)y * s->w, (uint8_t *)s->px + (size_t)y * s->pitch, (size_t)s->w * 4);
            shadow_of = t;
            shadow_new = 1;
        }
    }
    if (s) s->px = NULL;
    r_UnlockTexture(t);
}

int SDL_RenderSetLogicalSize(SDL_Renderer *r, int w, int h) {
    if (r == ren1) {
        logical_w = w;
        logical_h = h;
        logical_on = 1;
    }
    return r_RenderSetLogicalSize(r, w, h);
}

void SDL_RenderGetLogicalSize(SDL_Renderer *r, int *w, int *h) {
    if (r == ren1) {
        if (w) *w = logical_w;
        if (h) *h = logical_h;
        return;
    }
    r_RenderGetLogicalSize(r, w, h);
}

int SDL_RenderClear(SDL_Renderer *r) {
    if (r == ren1) apply_logical();
    return r_RenderClear(r);
}

int SDL_RenderCopy(SDL_Renderer *r, SDL_Texture *t, const SDL_Rect *src, const SDL_Rect *dst) {
    if (r != ren1) return r_RenderCopy(r, t, src, dst);
    if (screen_of(t)) {
        if (ndrawn < 2) {
            drawn[ndrawn] = t;
            drawn_dst[ndrawn] = dst ? *dst : (SDL_Rect){0, 0, logical_w, logical_h};
            ndrawn++;
        }
        return 0;
    }
    apply_logical();
    return r_RenderCopy(r, t, src, dst);
}

static void open_bottom(void) {
    static int failed;
    if (win2 || failed) return;
    display_size(&win2_w, &win2_h);
    win2 = r_CreateWindow("[w2] DraStic", SDL_WINDOWPOS_UNDEFINED, SDL_WINDOWPOS_UNDEFINED, win2_w, win2_h,
                          SDL_WINDOW_SHOWN | SDL_WINDOW_BORDERLESS);
    // no vsync here: DraStic's own window already waits for it
    ren2 = win2 ? r_CreateRenderer(win2, -1, SDL_RENDERER_ACCELERATED) : NULL;
    if (!ren2) {
        LOG("no second window: %s\n", SDL_GetError());
        failed = 1;
        return;
    }
    win2_id = SDL_GetWindowID(win2);
    SDL_SetRenderDrawColor(ren2, 0, 0, 0, 255);
    int ow = win2_w, oh = win2_h;
    SDL_GetRendererOutputSize(ren2, &ow, &oh);
    dst2 = fit_4_3(ow, oh);
    SDL_RendererInfo info;
    if (SDL_GetRendererInfo(ren2, &info) == 0) LOG("second window %dx%d, renderer %s\n", ow, oh, info.name);
}

static void draw_bottom(SDL_Texture *bottom) {
    open_bottom();
    if (!ren2 || !bottom || bottom != shadow_of || !shadow_new) return;
    if (tex2_w != shadow_w || tex2_h != shadow_h) {
        if (tex2) r_DestroyTexture(tex2);
        tex2 = r_CreateTexture(ren2, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, shadow_w, shadow_h);
        if (!tex2) return;
        SDL_SetTextureBlendMode(tex2, SDL_BLENDMODE_NONE);
        SDL_SetTextureScaleMode(tex2, SDL_ScaleModeLinear);
        tex2_w = shadow_w;
        tex2_h = shadow_h;
    }
    SDL_UpdateTexture(tex2, NULL, shadow, shadow_w * 4);
    shadow_new = 0;
    r_RenderClear(ren2);
    r_RenderCopy(ren2, tex2, NULL, &dst2);
    r_RenderPresent(ren2);
}

void SDL_RenderPresent(SDL_Renderer *r) {
    if (r != ren1 || !ndrawn) {
        if (r == ren1) apply_logical();
        r_RenderPresent(r);
        return;
    }
    SDL_Texture *top = drawn[0], *bottom = NULL;
    if (ndrawn == 2) {
        SDL_Rect a = drawn_dst[0], b = drawn_dst[1];
        int dy = (b.y + b.h / 2) - (a.y + a.h / 2), dx = (b.x + b.w / 2) - (a.x + a.w / 2);
        int second_lower = abs(dy) >= abs(dx) ? dy > 0 : dx > 0;
        top = second_lower ? drawn[0] : drawn[1];
        bottom = second_lower ? drawn[1] : drawn[0];
    }
    ndrawn = 0;
    if (bottom) {
        draw_bottom(bottom);
        last_bottom = bottom;
    }
    Uint8 cr, cg, cb, ca;
    SDL_GetRenderDrawColor(ren1, &cr, &cg, &cb, &ca);
    r_RenderSetLogicalSize(ren1, 0, 0);
    logical_on = 0;
    SDL_RenderSetViewport(ren1, NULL);
    SDL_SetRenderDrawColor(ren1, 0, 0, 0, 255);
    r_RenderClear(ren1);
    int ow = 640, oh = 480;
    SDL_GetRendererOutputSize(ren1, &ow, &oh);
    SDL_Rect d = fit_4_3(ow, oh);
    if (top) r_RenderCopy(ren1, top, NULL, &d);
    SDL_SetRenderDrawColor(ren1, cr, cg, cb, ca);
    r_RenderPresent(ren1);
}

// ---------------------------------------------------------------- input

#define QN 64
#define EV_BARRIER 0xFFFF0001u
static SDL_Event queue[QN];
static int qhead, qtail;
static int stylus_x = -1, stylus_y = -1;
static int touching, touch_outside, saw_finger;
static SDL_FingerID finger;

static void push(const SDL_Event *e) {
    int next = (qhead + 1) % QN;
    if (next == qtail) return;
    queue[qhead] = *e;
    qhead = next;
}

static void stylus_move(int x, int y, int pressed, int resync) {
    SDL_Event e;
    Uint32 ts = SDL_GetTicks();
    if (resync || stylus_x < 0) {
        memset(&e, 0, sizeof e);
        e.motion = (SDL_MouseMotionEvent){.type = SDL_MOUSEMOTION, .timestamp = ts, .windowID = win1_id,
                                          .xrel = -4096, .yrel = -4096};
        push(&e);
        stylus_x = stylus_y = 0;
        memset(&e, 0, sizeof e);
        e.type = EV_BARRIER;
        push(&e);
    }
    if (x == stylus_x && y == stylus_y) return;
    memset(&e, 0, sizeof e);
    e.motion = (SDL_MouseMotionEvent){.type = SDL_MOUSEMOTION, .timestamp = ts, .windowID = win1_id,
                                      .state = pressed ? SDL_BUTTON_LMASK : 0, .x = x, .y = y,
                                      .xrel = x - stylus_x, .yrel = y - stylus_y};
    push(&e);
    stylus_x = x;
    stylus_y = y;
}

// a touch on the second window; fx, fy from 0 to 1 across the window
static void touch(int change, int down, float fx, float fy) {
    float px = fx * win2_w, py = fy * win2_h;
    if (change && down) touch_outside = px < dst2.x || px >= dst2.x + dst2.w || py < dst2.y || py >= dst2.y + dst2.h;
    if (touch_outside) {
        if (change && !down) touch_outside = 0;
        return;
    }
    int x = (int)((px - dst2.x) * 256 / dst2.w), y = (int)((py - dst2.y) * 192 / dst2.h);
    x = x < 0 ? 0 : x > 255 ? 255 : x;
    y = y < 0 ? 0 : y > 191 ? 191 : y;
    if (debug && change) LOG("touch %s at %d,%d\n", down ? "down" : "up", x, y);
    stylus_move(x, y, down, change && down);
    if (change) {
        SDL_Event e;
        memset(&e, 0, sizeof e);
        e.button = (SDL_MouseButtonEvent){.type = down ? SDL_MOUSEBUTTONDOWN : SDL_MOUSEBUTTONUP,
                                          .timestamp = SDL_GetTicks(), .windowID = win1_id, .button = SDL_BUTTON_LEFT,
                                          .state = down ? SDL_PRESSED : SDL_RELEASED, .clicks = 1, .x = x, .y = y};
        push(&e);
    }
}

// true when the event is the second window's touch or mouse input, which becomes the stylus
static int stylus_event(const SDL_Event *e) {
    switch (e->type) {
    case SDL_FINGERDOWN:
    case SDL_FINGERUP:
    case SDL_FINGERMOTION:
        if (!win2 || e->tfinger.windowID != win2_id) return 0;
        saw_finger = 1;
        if (e->type == SDL_FINGERDOWN && !touching) {
            touching = 1;
            finger = e->tfinger.fingerId;
            touch(1, 1, e->tfinger.x, e->tfinger.y);
        } else if (touching && e->tfinger.fingerId == finger) {
            if (e->type == SDL_FINGERUP) touching = 0;
            touch(e->type == SDL_FINGERUP, e->type != SDL_FINGERUP, e->tfinger.x, e->tfinger.y);
        }
        return 1;
    case SDL_MOUSEMOTION:
        if (!win2 || e->motion.windowID != win2_id || e->motion.which == SDL_TOUCH_MOUSEID || saw_finger) return 0;
        if (touching) touch(0, 1, (float)e->motion.x / win2_w, (float)e->motion.y / win2_h);
        return 1;
    case SDL_MOUSEBUTTONDOWN:
    case SDL_MOUSEBUTTONUP:
        if (!win2 || e->button.windowID != win2_id || e->button.which == SDL_TOUCH_MOUSEID || saw_finger) return 0;
        if (e->button.button == SDL_BUTTON_LEFT && touching != (e->type == SDL_MOUSEBUTTONDOWN)) {
            touching = e->type == SDL_MOUSEBUTTONDOWN;
            touch(1, touching, (float)e->button.x / win2_w, (float)e->button.y / win2_h);
        }
        return 1;
    }
    return 0;
}

int SDL_PollEvent(SDL_Event *e) {
    for (;;) {
        if (qhead != qtail) {
            if (!e) return 1;
            if (queue[qtail].type == EV_BARRIER) {
                qtail = (qtail + 1) % QN;
                return 0;
            }
            *e = queue[qtail];
            qtail = (qtail + 1) % QN;
            return 1;
        }
        int r = r_PollEvent(e);
        if (!r || !e) return r;
        if (debug && (e->type >= SDL_MOUSEMOTION && e->type <= SDL_MOUSEWHEEL))
            LOG("mouse event %#x window %u which %u\n", e->type, e->motion.windowID, e->motion.which);
        if (debug && e->type >= SDL_FINGERDOWN && e->type <= SDL_FINGERMOTION)
            LOG("finger event %#x window %u %.3f,%.3f\n", e->type, e->tfinger.windowID, e->tfinger.x, e->tfinger.y);
        if (stylus_event(e)) continue;
        switch (e->type) {
        // DraStic's controls name joystick 0; Steam's virtual pad can have another instance ID
        case SDL_JOYAXISMOTION:
        case SDL_JOYBALLMOTION:
        case SDL_JOYHATMOTION:
        case SDL_JOYBUTTONDOWN:
        case SDL_JOYBUTTONUP:
            e->jaxis.which = 0;
            return 1;
        // touches and the pointer on the top screen are not the DS's
        case SDL_FINGERDOWN:
        case SDL_FINGERUP:
        case SDL_FINGERMOTION:
        case SDL_MOUSEMOTION:
        case SDL_MOUSEBUTTONDOWN:
        case SDL_MOUSEBUTTONUP:
        case SDL_MOUSEWHEEL:
            continue;
        case SDL_WINDOWEVENT:
            if (win2 && e->window.windowID == win2_id) continue;
            return 1;
        }
        return 1;
    }
}

// ---------------------------------------------------------------- pacing

void SDL_Delay(Uint32 ms) {
    static void (*real)(Uint32);
    if (!real) real = (void (*)(Uint32))dlsym(RTLD_NEXT, "SDL_Delay");
    if (ms == 0) {
        usleep(500);
        return;
    }
    real(ms);
}

// DraStic's audio state, the userdata of its callback (r2.5.2.x): a ring of 65536 int16 samples, then at 0x40008
// the read and write positions and at 0x40018 its size; DraStic waits while the ring holds 3/4 of that size.
#define RING_STATE 0x40008
#define AUDIO_FRAMES 256
#define FULL_CALLBACKS 16
static SDL_AudioCallback drastic_callback;
static int full_callbacks, dropped;

static void audio_callback(void *user, Uint8 *stream, int len) {
    volatile Uint32 *ring = (Uint32 *)((char *)user + RING_STATE);
    Uint32 rd = ring[0], wr = ring[1];
    int level = (wr - rd) & 0xffff, need = len / 2;
    full_callbacks = level >= (int)(ring[4] * 3 / 4) ? full_callbacks + 1 : 0;
    // full for this long means DraStic is stuck behind its clock: skip audio so it can catch up
    if (full_callbacks >= FULL_CALLBACKS && level > need + 1024) {
        ring[0] = (wr - need - 1024) & 0xffff;
        full_callbacks = 0;
        if (debug) LOG("audio buffer full, skipped %d samples (%d so far)\n", level - need - 1024, ++dropped);
    }
    drastic_callback(user, stream, len);
}

int SDL_OpenAudio(SDL_AudioSpec *desired, SDL_AudioSpec *obtained) {
    static int (*real)(SDL_AudioSpec *, SDL_AudioSpec *);
    if (!real) real = (int (*)(SDL_AudioSpec *, SDL_AudioSpec *))dlsym(RTLD_NEXT, "SDL_OpenAudio");
    if (desired->callback && desired->samples > AUDIO_FRAMES) {
        drastic_callback = desired->callback;
        desired->callback = audio_callback;
        desired->samples = AUDIO_FRAMES;
    }
    return real(desired, obtained);
}

// ---------------------------------------------------------------- 3D threads

static uintptr_t exe_start, exe_end;

__attribute__((constructor)) static void find_exe(void) {
    const ElfW(Phdr) *ph = (const ElfW(Phdr) *)getauxval(AT_PHDR);
    size_t n = getauxval(AT_PHNUM);
    uintptr_t base = 0;
    for (size_t i = 0; i < n; i++)
        if (ph[i].p_type == PT_PHDR) base = (uintptr_t)ph - ph[i].p_vaddr;
    for (size_t i = 0; i < n; i++)
        if (ph[i].p_type == PT_LOAD && (ph[i].p_flags & PF_X)) {
            exe_start = base + ph[i].p_vaddr;
            exe_end = exe_start + ph[i].p_memsz;
        }
}

int pthread_cond_wait(pthread_cond_t *cond, pthread_mutex_t *mutex) {
    static int (*real)(pthread_cond_t *, pthread_mutex_t *);
    if (!real) real = (int (*)(pthread_cond_t *, pthread_mutex_t *))dlsym(RTLD_NEXT, "pthread_cond_wait");
    uintptr_t caller = (uintptr_t)__builtin_return_address(0);
    if (caller < exe_start || caller >= exe_end) return real(cond, mutex);
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    t.tv_nsec += 5000000;
    if (t.tv_nsec >= 1000000000) {
        t.tv_sec++;
        t.tv_nsec -= 1000000000;
    }
    int r = pthread_cond_timedwait(cond, mutex, &t);
    if (r == ETIMEDOUT) {
        if (debug) {
            static int timeouts;
            int n = __atomic_add_fetch(&timeouts, 1, __ATOMIC_RELAXED);
            if (n % 1000 == 1) LOG("%d timed-out waits in DraStic's threads\n", n);
        }
        return 0;
    }
    return r;
}
