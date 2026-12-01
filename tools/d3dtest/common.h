// Shared by d3d9test.cpp, d3d10test.cpp and d3d11test.cpp: window, scene data, timing, readback output.
#include <windows.h>
#include <math.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define W 640
#define H 480
#define GX 64
#define GY 32
#define NQUADS 600
#define NFILL 8
#define TEXSZ 256
#define MAXQV ((NQUADS + NFILL) * 6)
#define MESH_VERTS ((GX + 1) * (GY + 1))
#define MESH_IDX (GX * GY * 6)
#define FIXED_T 0.3f

struct Vtx { float x, y, z; uint32_t c; float u, v; };

static FILE *g_log;
static const char *g_api;
static char g_prefix[MAX_PATH];

static void lg(const char *fmt, ...) {
  char buf[1024];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof buf, fmt, ap);
  va_end(ap);
  fprintf(stdout, "%s\n", buf);
  fflush(stdout);
  if (g_log) { fprintf(g_log, "%s\n", buf); fflush(g_log); }
}

static void init_log(const char *api, const char *prefix) {
  g_api = api;
  snprintf(g_prefix, sizeof g_prefix, "%s", prefix);
  char path[MAX_PATH + 8];
  snprintf(path, sizeof path, "%s.log", prefix);
  g_log = fopen(path, "w");
  if (!g_log) printf("cannot open %s for writing; logging to stdout only\n", path);
}

[[noreturn]] static void fail(const char *stage, long hr) {
  lg("RESULT api=%s status=failed stage=%s hr=0x%08lx", g_api, stage, (unsigned long)hr);
  exit(2);
}

static double now_ms() {
  static LARGE_INTEGER f;
  LARGE_INTEGER c;
  if (!f.QuadPart) QueryPerformanceFrequency(&f);
  QueryPerformanceCounter(&c);
  return (double)c.QuadPart * 1000.0 / (double)f.QuadPart;
}

static LRESULT CALLBACK wndproc(HWND h, UINT m, WPARAM w, LPARAM l) {
  if (m == WM_CLOSE || (m == WM_KEYDOWN && w == VK_ESCAPE)) { PostQuitMessage(0); return 0; }
  return DefWindowProcA(h, m, w, l);
}

static HWND make_window(const char *title) {
  WNDCLASSA wc = {};
  wc.lpfnWndProc = wndproc;
  wc.hInstance = GetModuleHandleA(NULL);
  wc.hCursor = LoadCursorA(NULL, (LPCSTR)IDC_ARROW);
  wc.lpszClassName = "d3dtest";
  RegisterClassA(&wc);
  RECT r = {0, 0, W, H};
  DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU;
  AdjustWindowRect(&r, style, FALSE);
  HWND h = CreateWindowA("d3dtest", title, style, 0, 0, r.right - r.left, r.bottom - r.top, NULL, NULL, wc.hInstance, NULL);
  ShowWindow(h, SW_SHOW);
  return h;
}

static bool pump() {
  MSG m;
  while (PeekMessageA(&m, NULL, 0, 0, PM_REMOVE)) {
    if (m.message == WM_QUIT) return false;
    TranslateMessage(&m);
    DispatchMessageA(&m);
  }
  return true;
}

// Row-vector matrices as in Direct3D: v' = v * M, stored row-major.
struct Mat { float m[16]; };
static Mat mat_id() { Mat r = {}; r.m[0] = r.m[5] = r.m[10] = r.m[15] = 1; return r; }
static Mat mat_mul(const Mat &a, const Mat &b) {
  Mat r = {};
  for (int i = 0; i < 4; i++)
    for (int j = 0; j < 4; j++)
      for (int k = 0; k < 4; k++) r.m[i * 4 + j] += a.m[i * 4 + k] * b.m[k * 4 + j];
  return r;
}
static Mat mat_rot_y(float a) { Mat r = mat_id(); r.m[0] = r.m[10] = cosf(a); r.m[2] = -sinf(a); r.m[8] = sinf(a); return r; }
static Mat mat_rot_x(float a) { Mat r = mat_id(); r.m[5] = r.m[10] = cosf(a); r.m[6] = sinf(a); r.m[9] = -sinf(a); return r; }
static Mat mat_move(float x, float y, float z) { Mat r = mat_id(); r.m[12] = x; r.m[13] = y; r.m[14] = z; return r; }
static Mat mat_persp(float fovy, float aspect, float zn, float zf) {
  Mat r = {};
  float ys = 1.0f / tanf(fovy * 0.5f);
  r.m[0] = ys / aspect; r.m[5] = ys; r.m[10] = zf / (zf - zn); r.m[11] = 1; r.m[14] = -zn * zf / (zf - zn);
  return r;
}
static Mat mat_ortho_px() {
  Mat r = mat_id();
  r.m[0] = 2.0f / W; r.m[5] = -2.0f / H; r.m[12] = -1; r.m[13] = 1;
  return r;
}
static Mat mesh_world(float t) { return mat_mul(mat_mul(mat_rot_y(t * 0.7f), mat_rot_x(-0.9f)), mat_move(0, 0, 3.2f)); }
static Mat mesh_proj() { return mat_persp(1.047f, (float)W / H, 0.5f, 20.0f); }

static float rnd(int i, int k) {
  uint32_t x = (uint32_t)i * 2654435761u ^ (uint32_t)k * 40503u;
  x ^= x >> 15; x *= 2246822519u; x ^= x >> 13; x *= 3266489917u; x ^= x >> 16;
  return (x & 0xffffff) / 16777216.0f;
}
static uint32_t argb(float a, float r, float g, float b) {
  return ((uint32_t)(a * 255) << 24) | ((uint32_t)(r * 255) << 16) | ((uint32_t)(g * 255) << 8) | (uint32_t)(b * 255);
}

// Terrain-like grid in [-1.2,1.2] x [-0.9,0.9], 4096 triangles.
static void build_mesh(Vtx *v, uint16_t *idx) {
  for (int j = 0; j <= GY; j++)
    for (int i = 0; i <= GX; i++) {
      float x = (float)i / GX * 2 - 1, y = (float)j / GY * 2 - 1;
      float z = 0.18f * sinf(x * 9) * cosf(y * 7);
      Vtx &p = v[j * (GX + 1) + i];
      p.x = x * 1.2f; p.y = y * 0.9f; p.z = z; p.u = x; p.v = y;
      p.c = argb(1, 0.5f + 2.5f * z, 0.45f + 0.3f * x, 0.8f - 2.5f * z);
    }
  for (int j = 0; j < GY; j++)
    for (int i = 0; i < GX; i++) {
      uint16_t a = j * (GX + 1) + i, b = a + 1, c = a + GX + 1, d = c + 1;
      uint16_t q[6] = {a, b, c, b, d, c};
      memcpy(idx, q, sizeof q);
      idx += 6;
    }
}

// Translucent full-screen layers first, then rotating textured quads. Returns the vertex count.
static int build_quads(Vtx *out, float t) {
  int n = 0;
  for (int q = 0; q < NFILL + NQUADS; q++) {
    float cx, cy, hs, ang, a, r, g, b;
    if (q < NFILL) {
      cx = W / 2; cy = H / 2; hs = 400; ang = t * 0.1f * (q + 1);
      a = 0.03f; r = rnd(q, 1); g = rnd(q, 2); b = rnd(q, 3);
    } else {
      int i = q - NFILL;
      cx = W / 2 + W * 0.45f * sinf(t * (0.3f + rnd(i, 1)) + rnd(i, 2) * 6.28f);
      cy = H / 2 + H * 0.45f * sinf(t * (0.3f + rnd(i, 3)) + rnd(i, 4) * 6.28f);
      hs = 15 + 45 * rnd(i, 5); ang = t * (rnd(i, 6) - 0.5f) * 4 + rnd(i, 7) * 6.28f;
      a = 0.35f + 0.45f * rnd(i, 8); r = 0.4f + 0.6f * rnd(i, 9); g = 0.4f + 0.6f * rnd(i, 10); b = 0.4f + 0.6f * rnd(i, 11);
    }
    float cs = cosf(ang) * hs, sn = sinf(ang) * hs;
    static const float cu[4][2] = {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}};
    Vtx c[4];
    for (int k = 0; k < 4; k++) {
      c[k].x = cx + cu[k][0] * cs - cu[k][1] * sn;
      c[k].y = cy + cu[k][0] * sn + cu[k][1] * cs;
      c[k].z = 0.5f; c[k].c = argb(a, r, g, b);
      c[k].u = cu[k][0] * 0.5f + 0.5f; c[k].v = cu[k][1] * 0.5f + 0.5f;
    }
    static const int o[6] = {0, 1, 2, 0, 2, 3};
    for (int k = 0; k < 6; k++) out[n++] = c[o[k]];
  }
  return n;
}

// BGRA texels: checkerboard under a soft round alpha falloff.
static void build_texture(uint32_t *px) {
  for (int y = 0; y < TEXSZ; y++)
    for (int x = 0; x < TEXSZ; x++) {
      float dx = (x - TEXSZ / 2) / (TEXSZ / 2.0f), dy = (y - TEXSZ / 2) / (TEXSZ / 2.0f);
      float r = sqrtf(dx * dx + dy * dy), a = 1.4f - 1.4f * r;
      a = a < 0 ? 0 : a > 1 ? 1 : a;
      bool chk = ((x / 32) + (y / 32)) & 1;
      px[y * TEXSZ + x] = chk ? argb(a, 1, 0.85f, 0.3f) : argb(a, 0.2f, 0.5f, 1);
    }
}

// Presence of DXVK strings in a loaded DLL image; reports which Direct3D implementation answered.
static void report_module(const char *name) {
  HMODULE h = GetModuleHandleA(name);
  if (!h) { lg("module %s: not loaded", name); return; }
  char path[MAX_PATH] = "?";
  GetModuleFileNameA(h, path, sizeof path);
  bool dxvk = false;
  uint8_t *p = (uint8_t *)h, *end = p + ((IMAGE_NT_HEADERS *)(p + ((IMAGE_DOS_HEADER *)p)->e_lfanew))->OptionalHeader.SizeOfImage;
  while (p < end && !dxvk) {
    MEMORY_BASIC_INFORMATION mbi;
    if (!VirtualQuery(p, &mbi, sizeof mbi)) break;
    if (mbi.State == MEM_COMMIT && !(mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD)))
      for (uint8_t *q = (uint8_t *)mbi.BaseAddress; q + 5 < (uint8_t *)mbi.BaseAddress + mbi.RegionSize; q++)
        if (q[0] == 'D' && q[1] == 'X' && q[2] == 'V' && q[3] == 'K' && q[4] == ':') { dxvk = true; break; }
    p = (uint8_t *)mbi.BaseAddress + mbi.RegionSize;
  }
  lg("module %s: %s dxvk_strings=%d", name, path, dxvk);
}

static uint32_t crc32_of(const uint8_t *d, size_t n) {
  uint32_t c = 0xffffffffu;
  for (size_t i = 0; i < n; i++) {
    c ^= d[i];
    for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xedb88320u & (0u - (c & 1)));
  }
  return ~c;
}

// bgra: W x H pixels, `pitch` bytes per row. Writes <prefix>.bmp and logs the checksum with the mean colour.
static uint32_t save_readback(const uint8_t *bgra, int pitch) {
  uint8_t *tight = (uint8_t *)malloc(W * H * 4);
  double sum[3] = {};
  for (int y = 0; y < H; y++)
    for (int x = 0; x < W; x++) {
      const uint8_t *s = bgra + y * pitch + x * 4;
      uint8_t *d = tight + (y * W + x) * 4;
      d[0] = s[0]; d[1] = s[1]; d[2] = s[2]; d[3] = 255;
      for (int k = 0; k < 3; k++) sum[k] += s[k];
    }
  char path[MAX_PATH + 8];
  snprintf(path, sizeof path, "%s.bmp", g_prefix);
  if (FILE *f = fopen(path, "wb")) {
    uint8_t hdr[54] = {'B', 'M'};
    uint32_t size = 54 + W * H * 3, off = 54, dib = 40, planes_bpp = 1 | (24 << 16);
    int32_t w = W, h = H;
    memcpy(hdr + 2, &size, 4); memcpy(hdr + 10, &off, 4); memcpy(hdr + 14, &dib, 4);
    memcpy(hdr + 18, &w, 4); memcpy(hdr + 22, &h, 4); memcpy(hdr + 26, &planes_bpp, 4);
    fwrite(hdr, 1, 54, f);
    for (int y = H - 1; y >= 0; y--)
      for (int x = 0; x < W; x++) fwrite(tight + (y * W + x) * 4, 1, 3, f);
    fclose(f);
  } else lg("cannot write %s", path);
  double n = (double)W * H;
  uint32_t crc = crc32_of(tight, W * H * 4);
  lg("READBACK frame_t=%.2f crc32=%08x mean_rgb=%.2f,%.2f,%.2f bmp=%s", FIXED_T, crc, sum[2] / n, sum[1] / n, sum[0] / n, path);
  free(tight);
  return crc;
}

static int cmp_d(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }

struct Stats {
  double *ft = (double *)malloc(sizeof(double) * 1000000);
  int n = 0, steady_n = 0;
  double t0 = 0, prev = 0, steady_t0 = -1;
  void start() { t0 = prev = now_ms(); }
  // Call after each Present; returns elapsed seconds since start().
  double frame() {
    double t = now_ms();
    // GetTickCount matches the time stamps of WINEDEBUG=+timestamp, so a stall can be matched to the Wine log.
    if (t - prev > 200) lg("LONGFRAME tick=%lu ms=%.1f frame=%d", (unsigned long)GetTickCount(), t - prev, n);
    if (n < 1000000) ft[n++] = t - prev;
    prev = t;
    if (steady_t0 >= 0) steady_n++;
    else if (t - t0 >= 2000) steady_t0 = t;
    return (t - t0) / 1000.0;
  }
  void report(const char *status, const char *adapter, uint32_t crc) {
    double end = now_ms(), sum = 0, low = 0;
    double *s = (double *)malloc(sizeof(double) * (n ? n : 1));
    memcpy(s, ft, sizeof(double) * n);
    for (int i = 0; i < n; i++) sum += ft[i];
    qsort(s, n, sizeof(double), cmp_d);
    int k = n / 100 > 0 ? n / 100 : 1, over50 = 0;
    for (int i = n - k; i >= 0 && i < n; i++) low += s[i];
    low /= k;
    for (int i = 0; i < n; i++) over50 += ft[i] > 50;
    double steady = steady_n > 0 && end - steady_t0 >= 1000 ? steady_n * 1000.0 / (end - steady_t0) : 0;
    lg("RESULT api=%s status=%s adapter=\"%s\" frames=%d seconds=%.2f avg_fps=%.2f steady_fps=%.2f p50_ms=%.2f p99_ms=%.2f low1pct_ms=%.2f low1pct_fps=%.2f max_ms=%.2f over50ms=%d crc32=%08x",
       g_api, status, adapter, n, (end - t0) / 1000, n * 1000.0 / sum, steady, n ? s[n / 2] : 0, n ? s[(int)(n * 0.99)] : 0, low, 1000.0 / low, n ? s[n - 1] : 0, over50, crc);
    free(s);
  }
};
