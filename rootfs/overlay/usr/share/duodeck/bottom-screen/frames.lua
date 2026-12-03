-- SPDX-License-Identifier: GPL-3.0-or-later
-- Reads the frame intervals gamescope publishes in $XDG_RUNTIME_DIR/gamescope-frames (packages/gamescope patch 0019):
-- one slot per frame of the focused app, written by gamescope alone.
local bit = require("bit")
local ffi = require("ffi")
local libc = require("libc")

ffi.cdef([[
typedef struct { uint64_t frame; uint32_t interval_us; uint32_t appid; } dd_frame_slot;
typedef struct { uint32_t version, capacity; uint64_t count; dd_frame_slot slots[256]; } dd_frames;
]])

local CAPACITY = 256
local RETRY = 3

local M = {}
local map, tried, seen = nil, -1e9, 0

local function open(now)
  if map or now - tried < RETRY then return map end
  tried = now
  local dir = os.getenv("XDG_RUNTIME_DIR")
  if not dir then return nil end
  local fd = ffi.C.open(dir .. "/gamescope-frames", bit.bor(libc.O_RDONLY, libc.O_CLOEXEC))
  if fd < 0 then return nil end
  local p = ffi.C.mmap(nil, ffi.sizeof("dd_frames"), libc.PROT_READ, libc.MAP_SHARED, fd, 0)
  ffi.C.close(fd)
  if p == ffi.cast("void *", -1) then return nil end
  local m = ffi.cast("const volatile dd_frames *", p)
  if m.version ~= 1 or m.capacity ~= CAPACITY then return nil end
  map, seen = m, tonumber(m.count)
  return map
end

function M.available(now)
  return open(now) ~= nil
end

-- Intervals in ms of appid's frames since the last call, oldest first. A slot whose frame number changed while it was
-- read was overwritten and is skipped.
function M.poll(now, appid)
  local m = open(now)
  if not m then return {} end
  local count = tonumber(m.count)
  if count < seen then seen = 0 end
  local first = math.max(seen, count - CAPACITY)
  local out = {}
  for n = first, count - 1 do
    local slot = m.slots[n % CAPACITY]
    local frame = tonumber(slot.frame)
    local us, app = slot.interval_us, slot.appid
    if frame == n + 1 and tonumber(slot.frame) == frame and app == appid and us > 0 then out[#out + 1] = us / 1000 end
  end
  seen = count
  return out
end

return M
