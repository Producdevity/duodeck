// SPDX-License-Identifier: GPL-3.0-or-later
// Writes what each connected display's primary plane scans out to <dir>/<connector>.png. Needs root.
// Overlay planes are not composed, and tiled or compressed framebuffers are refused.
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

// rows: h lines of one filter byte plus w RGB pixels, stored uncompressed so zlib is not needed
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

static int capture(int fd, const struct drm_mode_crtc *crtc, const char *path) {
  struct drm_mode_fb_cmd2 fb = {.fb_id = crtc->fb_id};
  if (ioctl(fd, DRM_IOCTL_MODE_GETFB2, &fb) || !fb.handles[0]) return perror("GETFB2"), -1;
  if ((fb.flags & DRM_MODE_FB_MODIFIERS) && fb.modifier[0] != DRM_FORMAT_MOD_LINEAR) {
    fprintf(stderr, "%s: modifier 0x%llx is not linear\n", path, (unsigned long long)fb.modifier[0]);
    return -1;
  }
  int bpp = fb.pixel_format == DRM_FORMAT_RGB565 ? 2 : 4;
  int bgr = fb.pixel_format == DRM_FORMAT_XBGR8888 || fb.pixel_format == DRM_FORMAT_ABGR8888;
  if (bpp == 4 && !bgr && fb.pixel_format != DRM_FORMAT_XRGB8888 && fb.pixel_format != DRM_FORMAT_ARGB8888) {
    fprintf(stderr, "%s: unsupported format %.4s\n", path, (const char *)&fb.pixel_format);
    return -1;
  }
  uint32_t w = crtc->mode.hdisplay, h = crtc->mode.vdisplay;
  if (crtc->x + w > fb.width || crtc->y + h > fb.height)
    return fprintf(stderr, "%s: scanout is outside the framebuffer\n", path), -1;

  struct drm_prime_handle prime = {.handle = fb.handles[0], .flags = DRM_CLOEXEC};
  if (ioctl(fd, DRM_IOCTL_PRIME_HANDLE_TO_FD, &prime)) return perror("PRIME_HANDLE_TO_FD"), -1;
  size_t size = fb.offsets[0] + (size_t)fb.pitches[0] * fb.height;
  uint8_t *map = mmap(NULL, size, PROT_READ, MAP_SHARED, prime.fd, 0);
  if (map == MAP_FAILED) return perror("mmap"), -1;
  struct dma_buf_sync sync = {.flags = DMA_BUF_SYNC_START | DMA_BUF_SYNC_READ};
  ioctl(prime.fd, DMA_BUF_IOCTL_SYNC, &sync);

  uint8_t *rows = malloc((size_t)h * (1 + 3 * (size_t)w)), *o = rows;
  if (!rows) return -1;
  for (uint32_t y = 0; y < h; y++) {
    const uint8_t *line = map + fb.offsets[0] + (size_t)(crtc->y + y) * fb.pitches[0] + (size_t)crtc->x * bpp;
    *o++ = 0;
    for (uint32_t x = 0; x < w; x++, line += bpp) {
      if (bpp == 2) {
        unsigned v = line[0] | line[1] << 8;
        *o++ = (v >> 11) * 255 / 31, *o++ = (v >> 5 & 63) * 255 / 63, *o++ = (v & 31) * 255 / 31;
      } else {
        *o++ = line[bgr ? 0 : 2], *o++ = line[1], *o++ = line[bgr ? 2 : 0];
      }
    }
  }
  sync.flags = DMA_BUF_SYNC_END | DMA_BUF_SYNC_READ;
  ioctl(prime.fd, DMA_BUF_IOCTL_SYNC, &sync);
  munmap(map, size);
  close(prime.fd);
  struct drm_gem_close gem = {.handle = fb.handles[0]};
  ioctl(fd, DRM_IOCTL_GEM_CLOSE, &gem);
  int ret = write_png(path, rows, w, h);
  free(rows);
  if (ret) perror(path);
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
      if (!crtc.crtc_id || ioctl(fd, DRM_IOCTL_MODE_GETCRTC, &crtc) || !crtc.fb_id || !crtc.mode_valid) {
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
