// SPDX-License-Identifier: GPL-3.0-or-later
// LD_PRELOAD library for steamwebhelper's browser process, set by steam-shims/taskset with STEAM_UI_LIGHT_EFFECTS=1.
// Chromium's --remote-debugging-pipe uses fds 3 and 4, but steamwebhelper closes every inherited fd above 2 when it
// starts, before Chromium reads them. In the browser process, when the command line has --remote-debugging-pipe
// and fds 3 and 4 are pipes, close() leaves those two open. Other processes are not touched, and the library takes
// itself out of LD_PRELOAD so Chromium's child processes do not load it.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int decided, keep;
static int (*real_close)(int);
static int (*real_close_range)(unsigned, unsigned, int);

static int is_pipe(int fd) {
  struct stat st;
  return fstat(fd, &st) == 0 && S_ISFIFO(st.st_mode);
}

static void drop_self_from_preload(void) {
  const char *pre = getenv("LD_PRELOAD");
  if (!pre)
    return;
  char *copy = strdup(pre), *out = calloc(1, strlen(pre) + 1), *save = NULL;
  if (!copy || !out) {
    free(copy);
    free(out);
    return;
  }
  for (char *tok = strtok_r(copy, ": ", &save); tok; tok = strtok_r(NULL, ": ", &save)) {
    if (strstr(tok, "steam-devtools-pipe"))
      continue;
    if (*out)
      strcat(out, ":");
    strcat(out, tok);
  }
  if (*out)
    setenv("LD_PRELOAD", out, 1);
  else
    unsetenv("LD_PRELOAD");
  free(copy);
  free(out);
}

// Decided on first use, because other libraries' constructors may close fds before this library's constructor runs.
static void decide(void) {
  if (decided)
    return;
  decided = 1;
  if (!real_close)
    real_close = (int (*)(int))dlsym(RTLD_NEXT, "close");
  int fd = open("/proc/self/cmdline", O_RDONLY | O_CLOEXEC);
  if (fd < 0)
    return;
  static char buf[1 << 16];
  size_t n = 0;
  ssize_t r;
  while (n < sizeof(buf) - 1 && (r = read(fd, buf + n, sizeof(buf) - 1 - n)) > 0)
    n += (size_t)r;
  real_close(fd);
  buf[n] = 0;
  int pipe_arg = 0;
  for (char *p = buf; p < buf + n; p += strlen(p) + 1) {
    if (!strncmp(p, "--type=", 7))
      return;
    if (!strcmp(p, "--remote-debugging-pipe"))
      pipe_arg = 1;
  }
  keep = pipe_arg && is_pipe(3) && is_pipe(4);
}

__attribute__((constructor)) static void init(void) {
  decide();
  drop_self_from_preload();
}

int close(int fd) {
  if (!real_close)
    real_close = (int (*)(int))dlsym(RTLD_NEXT, "close");
  decide();
  if (keep && (fd == 3 || fd == 4))
    return 0;
  return real_close(fd);
}

int close_range(unsigned first, unsigned last, int flags) {
  if (!real_close_range)
    real_close_range = (int (*)(unsigned, unsigned, int))dlsym(RTLD_NEXT, "close_range");
  decide();
  if (!real_close_range)
    return -1;
  if (!keep || last < 3 || first > 4)
    return real_close_range(first, last, flags);
  int rc = 0;
  if (first < 3)
    rc |= real_close_range(first, 2, flags);
  if (last > 4)
    rc |= real_close_range(first > 5 ? first : 5, last, flags);
  return rc;
}
