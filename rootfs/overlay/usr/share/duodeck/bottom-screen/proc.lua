-- SPDX-License-Identifier: GPL-3.0-or-later
-- Runs a shell command and reads its output with read(2). io.popen would not do: a thread blocked in fgets on a
-- popen stream keeps that stream locked, and glibc's fflush-everything (taken by another thread's popen) then waits
-- for that lock while holding the lock every fopen needs, which froze the whole app.
local ffi = require("ffi")
ffi.cdef([[
int pipe2(int fds[2], int flags);
int close(int fd);
long read(int fd, void *buf, size_t n);
int waitpid(int pid, int *status, int options);
int posix_spawn_file_actions_init(void *fa);
int posix_spawn_file_actions_destroy(void *fa);
int posix_spawn_file_actions_adddup2(void *fa, int fd, int newfd);
int posix_spawn_file_actions_addclose(void *fa, int fd);
int posix_spawn_file_actions_addopen(void *fa, int fd, const char *path, int oflag, unsigned int mode);
int posix_spawnattr_init(void *attr);
int posix_spawnattr_destroy(void *attr);
int posix_spawnattr_setflags(void *attr, short flags);
int posix_spawnattr_setsigmask(void *attr, const void *mask);
int posix_spawn(int *pid, const char *path, const void *fa, const void *attr, char *const argv[], char *const envp[]);
extern char **environ;
]])

local C = ffi.C
local O_RDONLY, O_WRONLY, O_CLOEXEC = 0, 1, 0x80000
local POSIX_SPAWN_SETSIGMASK = 8

local M = {}

local function start(cmd)
  local fds = ffi.new("int[2]")
  -- Close-on-exec, or a command another thread starts at the same time inherits the write end, and a long-lived one
  -- (pactl subscribe) would keep this read from ever seeing the end of the output.
  if C.pipe2(fds, O_CLOEXEC) ~= 0 then return nil end
  local fa = ffi.new("char[512]")
  C.posix_spawn_file_actions_init(fa)
  C.posix_spawn_file_actions_addopen(fa, 0, "/dev/null", O_RDONLY, 0)
  C.posix_spawn_file_actions_adddup2(fa, fds[1], 1)
  C.posix_spawn_file_actions_addopen(fa, 2, "/dev/null", O_WRONLY, 0)
  C.posix_spawn_file_actions_addclose(fa, fds[0])
  C.posix_spawn_file_actions_addclose(fa, fds[1])
  -- LÖVE and SDL block signals in their threads; the command starts with an empty mask so it can be stopped
  local attr, mask = ffi.new("char[512]"), ffi.new("char[128]")
  C.posix_spawnattr_init(attr)
  C.posix_spawnattr_setsigmask(attr, mask)
  C.posix_spawnattr_setflags(attr, POSIX_SPAWN_SETSIGMASK)
  local argv = ffi.new("char *[4]")
  local sh, dash_c, line = ffi.new("char[8]", "/bin/sh"), ffi.new("char[3]", "-c"), ffi.new("char[?]", #cmd + 1, cmd)
  argv[0], argv[1], argv[2], argv[3] = sh, dash_c, line, nil
  local pid = ffi.new("int[1]")
  local rc = C.posix_spawn(pid, "/bin/sh", fa, attr, argv, C.environ)
  C.posix_spawn_file_actions_destroy(fa)
  C.posix_spawnattr_destroy(attr)
  C.close(fds[1])
  if rc ~= 0 then
    C.close(fds[0])
    return nil
  end
  return fds[0], pid[0]
end

-- Calls on_chunk(string) for every piece of output until the command closes its output; returns when it has exited.
function M.stream(cmd, on_chunk)
  local fd, pid = start(cmd)
  if not fd then return false end
  local buf = ffi.new("char[4096]")
  while true do
    local n = tonumber(C.read(fd, buf, 4096))
    if n <= 0 then break end
    on_chunk(ffi.string(buf, n))
  end
  C.close(fd)
  C.waitpid(pid, nil, 0)
  return true
end

function M.run(cmd)
  local parts = {}
  M.stream(cmd, function(s) parts[#parts + 1] = s end)
  return table.concat(parts)
end

function M.lines(cmd, on_line)
  local rest = ""
  M.stream(cmd, function(chunk)
    rest = rest .. chunk
    local nl = rest:find("\n", 1, true)
    while nl do
      on_line(rest:sub(1, nl - 1))
      rest = rest:sub(nl + 1)
      nl = rest:find("\n", 1, true)
    end
  end)
end

return M
