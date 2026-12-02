// SPDX-License-Identifier: GPL-3.0-or-later
// Writes what each connected display shows to <dir>/<connector>.png: every plane on its CRTC, blended in zpos
// order. Needs root. A plane with a tiled or compressed framebuffer makes that display fail.
#include <drm/drm.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_mode.h>
#include <fcntl.h>
#include <linux/dma-buf.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#define PTR(p) ((uint64_t)(uintptr_t)(p))

static uint32_t crc_update(uint32_t c, const uint8_t *p, size_t n) {
  while (n--) {
    c ^= *p++;
    for (int k = 0; k < 8; k++) c = c >> 1 ^ (c & 1 ? 0xedb88320u : 0);
  }
  return c;
}

static void put32(uint8_t *p, uint32_t v) {
  p[0] = v >> 24, p[1] = v >> 16, p[2] = v >> 8, p[3] = v;
}

static void chunk(FILE *f, const char *type, const uint8_t *data, size_t n) {
  uint8_t word[4];
  put32(word, n);
  fwrite(word, 1, 4, f);
  fwrite(type, 1, 4, f);
  fwrite(data, 1, n, f);
  put32(word, ~crc_update(crc_update(~0u, (const uint8_t *)type, 4), data, n));
  fwrite(word, 1, 4, f);
}

// Rows are stored uncompressed so zlib is not needed.
static int write_png(const char *path, const uint8_t *rows, uint32_t w, uint32_t h) {
  size_t raw = (size_t)h * (1 + 3 * (size_t)w);
  uint8_t *z = malloc(raw + raw / 65535 * 5 + 16), *o = z;
  if (!z) return -1;
  *o++ = 0x78, *o++ = 0x01;
  for (size_t off = 0; off < raw;) {
    size_t n = raw - off > 65535 ? 65535 : raw - off;
    *o++ = off + n == raw;
    *o++ = n, *o++ = n >> 8, *o++ = ~n, *o++ = ~n >> 8;
    memcpy(o, rows + off, n);
    o += n, off += n;
  }
  uint32_t a = 1, b = 0;
  for (size_t i = 0; i < raw; i++) a = (a + rows[i]) % 65521, b = (b + a) % 65521;
  put32(o, b << 16 | a);
  o += 4;
  uint8_t ihdr[13] = {0};
  put32(ihdr, w), put32(ihdr + 4, h);
  ihdr[8] = 8, ihdr[9] = 2;
  FILE *f = fopen(path, "wb");
  if (!f) return -1;
  fwrite("\x89PNG\r\n\x1a\n", 1, 8, f);
  chunk(f, "IHDR", ihdr, sizeof ihdr);
  chunk(f, "IDAT", z, o - z);
  chunk(f, "IEND", z, 0);
  free(z);
  return fclose(f);
}

struct layer {
  uint32_t plane, fb, cw, ch, sx, sy, sw, sh, alpha;
  int32_t cx, cy;
  int64_t zpos;
  int blend;  // 0 none, 1 premultiplied, 2 coverage
};

static int load_layer(int fd, struct layer *l) {
  uint32_t ids[64];
  uint64_t vals[64];
  struct drm_mode_obj_get_properties op = {.obj_id = l->plane, .obj_type = DRM_MODE_OBJECT_PLANE,
                                           .count_props = 64, .props_ptr = PTR(ids), .prop_values_ptr = PTR(vals)};
  if (ioctl(fd, DRM_IOCTL_MODE_OBJ_GETPROPERTIES, &op)) return -1;
  l->alpha = 0xffff, l->blend = 1;
  for (uint32_t i = 0; i < op.count_props && i < 64; i++) {
    struct drm_mode_property_enum en[32];
    struct drm_mode_get_property gp = {.prop_id = ids[i], .count_enum_blobs = 32, .enum_blob_ptr = PTR(en)};
    if (ioctl(fd, DRM_IOCTL_MODE_GETPROPERTY, &gp)) continue;
    uint64_t v = vals[i];
    if (!strcmp(gp.name, "CRTC_X")) l->cx = (int32_t)v;
    else if (!strcmp(gp.name, "CRTC_Y")) l->cy = (int32_t)v;
    else if (!strcmp(gp.name, "CRTC_W")) l->cw = v;
    else if (!strcmp(gp.name, "CRTC_H")) l->ch = v;
    else if (!strcmp(gp.name, "SRC_X")) l->sx = v >> 16;
    else if (!strcmp(gp.name, "SRC_Y")) l->sy = v >> 16;
    else if (!strcmp(gp.name, "SRC_W")) l->sw = v >> 16;
    else if (!strcmp(gp.name, "SRC_H")) l->sh = v >> 16;
    else if (!strcmp(gp.name, "zpos")) l->zpos = v;
    else if (!strcmp(gp.name, "alpha")) l->alpha = v;
    else if (!strcmp(gp.name, "pixel blend mode"))
      for (uint32_t j = 0; j < gp.count_enum_blobs && j < 32; j++)
        if (en[j].value == v) l->blend = !strcmp(en[j].name, "None") ? 0 : !strcmp(en[j].name, "Coverage") ? 2 : 1;
  }
  return l->cw && l->ch && l->sw && l->sh ? 0 : -1;
}

// Blends one plane onto rows (RGB, a filter byte before each row).
static int blend_layer(int fd, const char *path, const struct layer *l, uint8_t *rows, uint32_t w, uint32_t h) {
  struct drm_mode_fb_cmd2 fb = {.fb_id = l->fb};
  if (ioctl(fd, DRM_IOCTL_MODE_GETFB2, &fb) || !fb.handles[0]) return perror("GETFB2"), -1;
  if ((fb.flags & DRM_MODE_FB_MODIFIERS) && fb.modifier[0] != DRM_FORMAT_MOD_LINEAR) {
    fprintf(stderr, "%s: plane %u: modifier 0x%llx is not linear\n", path, l->plane,
            (unsigned long long)fb.modifier[0]);
    return -1;
  }
  uint32_t f = fb.pixel_format;
  int bpp = f == DRM_FORMAT_RGB565 ? 2 : 4;
  int bgr = f == DRM_FORMAT_XBGR8888 || f == DRM_FORMAT_ABGR8888;
  int argb = f == DRM_FORMAT_ARGB8888 || f == DRM_FORMAT_ABGR8888;
  if (bpp == 4 && !bgr && f != DRM_FORMAT_XRGB8888 && !argb) {
    fprintf(stderr, "%s: plane %u: unsupported format %.4s\n", path, l->plane, (const char *)&f);
    return -1;
  }
  if (l->sx + l->sw > fb.width || l->sy + l->sh > fb.height)
    return fprintf(stderr, "%s: plane %u: source is outside the framebuffer\n", path, l->plane), -1;

  struct drm_prime_handle prime = {.handle = fb.handles[0], .flags = DRM_CLOEXEC};
  if (ioctl(fd, DRM_IOCTL_PRIME_HANDLE_TO_FD, &prime)) return perror("PRIME_HANDLE_TO_FD"), -1;
  size_t size = fb.offsets[0] + (size_t)fb.pitches[0] * fb.height;
  uint8_t *map = mmap(NULL, size, PROT_READ, MAP_SHARED, prime.fd, 0);
  if (map == MAP_FAILED) return perror("mmap"), -1;
  struct dma_buf_sync sync = {.flags = DMA_BUF_SYNC_START | DMA_BUF_SYNC_READ};
  ioctl(prime.fd, DMA_BUF_IOCTL_SYNC, &sync);

  unsigned pa = l->alpha >> 8;
  for (int64_t y = l->cy < 0 ? 0 : l->cy; y < (int64_t)l->cy + l->ch && y < h; y++) {
    const uint8_t *src = map + fb.offsets[0] + (size_t)(l->sy + (y - l->cy) * l->sh / l->ch) * fb.pitches[0];
    for (int64_t x = l->cx < 0 ? 0 : l->cx; x < (int64_t)l->cx + l->cw && x < w; x++) {
      const uint8_t *px = src + (size_t)(l->sx + (x - l->cx) * l->sw / l->cw) * bpp;
      unsigned c[3], a = 255;
      if (bpp == 2) {
        unsigned v = px[0] | px[1] << 8;
        c[0] = (v >> 11) * 255 / 31, c[1] = (v >> 5 & 63) * 255 / 63, c[2] = (v & 31) * 255 / 31;
      } else {
        c[0] = px[bgr ? 0 : 2], c[1] = px[1], c[2] = px[bgr ? 2 : 0];
        if (argb && l->blend) a = px[3];
      }
      uint8_t *d = rows + (size_t)y * (1 + 3 * (size_t)w) + 1 + 3 * (size_t)x;
      unsigned ea = a * pa / 255;
      for (int k = 0; k < 3; k++) {
        unsigned v = l->blend == 2 ? (c[k] * ea + d[k] * (255 - ea)) / 255
                                   : c[k] * pa / 255 + d[k] * (255 - ea) / 255;
        d[k] = v > 255 ? 255 : v;
      }
    }
  }
  sync.flags = DMA_BUF_SYNC_END | DMA_BUF_SYNC_READ;
  ioctl(prime.fd, DMA_BUF_IOCTL_SYNC, &sync);
  munmap(map, size);
  close(prime.fd);
  struct drm_gem_close gem = {.handle = fb.handles[0]};
  ioctl(fd, DRM_IOCTL_GEM_CLOSE, &gem);
  return 0;
}

static int capture(int fd, const struct drm_mode_crtc *crtc, const char *path) {
  uint32_t pids[32];
  struct drm_mode_get_plane_res pr = {.count_planes = 32, .plane_id_ptr = PTR(pids)};
  if (ioctl(fd, DRM_IOCTL_MODE_GETPLANERESOURCES, &pr)) return perror("GETPLANERESOURCES"), -1;
  struct layer layers[32];
  int n = 0;
  for (uint32_t i = 0; i < pr.count_planes && i < 32; i++) {
    struct drm_mode_get_plane gp = {.plane_id = pids[i]};
    struct layer l = {.plane = pids[i], .zpos = i};
    if (ioctl(fd, DRM_IOCTL_MODE_GETPLANE, &gp) || gp.crtc_id != crtc->crtc_id || !gp.fb_id) continue;
    l.fb = gp.fb_id;
    int64_t order = l.zpos;
    l.zpos = -1;
    if (load_layer(fd, &l)) continue;
    // planes without a zpos property keep their enumeration order
    if (l.zpos < 0) l.zpos = order;
    int j = n++;
    for (; j > 0 && layers[j - 1].zpos > l.zpos; j--) layers[j] = layers[j - 1];
    layers[j] = l;
  }
  if (!n) return fprintf(stderr, "%s: no plane is scanning out\n", path), -1;

  uint32_t w = crtc->mode.hdisplay, h = crtc->mode.vdisplay;
  uint8_t *rows = calloc(h, 1 + 3 * (size_t)w);
  if (!rows) return -1;
  int ret = 0;
  for (int i = 0; i < n && !ret; i++) ret = blend_layer(fd, path, &layers[i], rows, w, h);
  if (!ret && (ret = write_png(path, rows, w, h))) perror(path);
  free(rows);
  return ret;
}

int main(int argc, char **argv) {
  const char *dir = argc > 1 ? argv[1] : ".";
  int captured = 0, failed = 0;
  for (int card = 0; card < 8; card++) {
    char node[32];
    snprintf(node, sizeof node, "/dev/dri/card%d", card);
    int fd = open(node, O_RDWR | O_CLOEXEC);
    if (fd < 0) continue;
    // plane geometry properties are only listed to atomic clients
    struct drm_set_client_cap cap = {.capability = DRM_CLIENT_CAP_UNIVERSAL_PLANES, .value = 1};
    ioctl(fd, DRM_IOCTL_SET_CLIENT_CAP, &cap);
    cap.capability = DRM_CLIENT_CAP_ATOMIC;
    ioctl(fd, DRM_IOCTL_SET_CLIENT_CAP, &cap);
    uint32_t ids[32];
    struct drm_mode_card_res res = {.count_connectors = 32, .connector_id_ptr = PTR(ids)};
    if (ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) || res.count_connectors > 32) {
      close(fd);
      continue;
    }
    for (uint32_t i = 0; i < res.count_connectors; i++) {
      // asking for one mode keeps the kernel from re-probing the connector
      struct drm_mode_modeinfo mode;
      struct drm_mode_get_connector con = {.connector_id = ids[i], .count_modes = 1, .modes_ptr = PTR(&mode)};
      if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &con) || con.connection != 1) continue;
      struct drm_mode_get_encoder enc = {.encoder_id = con.encoder_id};
      struct drm_mode_crtc crtc = {0};
      char path[512], name[32];
      if (con.connector_type == DRM_MODE_CONNECTOR_DSI)
        snprintf(name, sizeof name, "DSI-%u", con.connector_type_id);
      else
        snprintf(name, sizeof name, "connector-%u", ids[i]);
      if (con.encoder_id && !ioctl(fd, DRM_IOCTL_MODE_GETENCODER, &enc)) crtc.crtc_id = enc.crtc_id;
      if (!crtc.crtc_id || ioctl(fd, DRM_IOCTL_MODE_GETCRTC, &crtc) || !crtc.mode_valid) {
        fprintf(stderr, "%s: nothing is being scanned out\n", name);
        failed++;
        continue;
      }
      snprintf(path, sizeof path, "%s/%s.png", dir, name);
      if (capture(fd, &crtc, path))
        failed++;
      else
        puts(path), captured++;
    }
    close(fd);
  }
  return failed || !captured;
}
