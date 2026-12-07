-- SPDX-License-Identifier: GPL-3.0-or-later
-- libc declarations shared by the modules: LuaJIT refuses a second declaration of the same function in one Lua state.
local ffi = require("ffi")
ffi.cdef([[
int open(const char *path, int flags, ...);
int close(int fd);
long read(int fd, void *buf, size_t n);
long write(int fd, const void *buf, size_t n);
long lseek(int fd, long offset, int whence);
long readlink(const char *path, char *buf, size_t n);
void *mmap(void *addr, size_t len, int prot, int flags, int fd, long offset);
int kill(int pid, int sig);
typedef struct { int fd; short events; short revents; } dd_pollfd;
int poll(dd_pollfd *fds, unsigned long n, int timeout);
typedef struct dd_dir dd_dir;
typedef struct { uint64_t ino; int64_t off; unsigned short reclen; unsigned char type; char name[256]; } dd_dirent;
dd_dir *opendir(const char *name);
dd_dirent *readdir(dd_dir *dir);
int closedir(dd_dir *dir);
]])
return {O_RDONLY = 0, O_WRONLY = 1, O_NONBLOCK = 0x800, O_CLOEXEC = 0x80000, POLLPRI = 2, POLLERR = 8, PROT_READ = 1, MAP_SHARED = 1, DT_DIR = 4}
