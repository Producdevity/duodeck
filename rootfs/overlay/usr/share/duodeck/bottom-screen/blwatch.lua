-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread: pushes {screen, value} whenever a backlight changes, whoever wrote it. The backlight core notifies pollers
-- of actual_brightness (POLLPRI) on every change.
require("love.thread")
local bit = require("bit")
local ffi = require("ffi")
local libc = require("libc")
local paths = ...
local out = love.thread.getChannel("backlight")

local screens, fds = {}, ffi.new("dd_pollfd[2]")
local n = 0
for screen, path in pairs(paths) do
  local fd = ffi.C.open(path .. "/actual_brightness", bit.bor(libc.O_RDONLY, libc.O_CLOEXEC))
  if fd >= 0 then
    fds[n].fd, fds[n].events = fd, bit.bor(libc.POLLPRI, libc.POLLERR)
    n = n + 1
    screens[n] = screen
  end
end
if n == 0 then return end

local buf = ffi.new("char[16]")
local function read_value(i)
  ffi.C.lseek(fds[i].fd, 0, 0)
  local got = tonumber(ffi.C.read(fds[i].fd, buf, 16))
  return got > 0 and tonumber(ffi.string(buf, got):match("%d+")) or nil
end

for i = 0, n - 1 do read_value(i) end
while true do
  if ffi.C.poll(fds, n, -1) > 0 then
    for i = 0, n - 1 do
      if fds[i].revents ~= 0 then
        local v = read_value(i)
        if v then out:push({screens[i + 1], v}) end
      end
    end
  end
end
