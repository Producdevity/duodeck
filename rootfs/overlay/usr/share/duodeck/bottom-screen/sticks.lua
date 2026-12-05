-- SPDX-License-Identifier: GPL-3.0-or-later
-- The sticks as Steam gets them: reads the input reports of the virtual Steam Deck controller InputPlumber presents
-- (hidraw, interface 2), after its calibration. Each report is 64 bytes, sent when something changes; the sticks are
-- four int16 at offset 48 (left X, left Y, right X, right Y), Y positive up.
local ffi = require("ffi")
local libc = require("libc")
local sys = require("sys")

local C = ffi.C
local O_NONBLOCK = 0x800
local EAGAIN = 11
local OPEN_GAP = 0.5
local REPORT, REPORT_INPUT, STICKS_AT = 64, 9, 48
-- A stick that reaches this much of its range is at the edge: full deflection is clamped to 1.
local EDGE = 0.98

local M = {}

local fd, next_try = nil, 0
local buf = ffi.new("uint8_t[?]", REPORT)
local state = nil

-- Interface 2 of the Steam Deck controller (28de:1205) carries the input reports.
local function find()
  for _, name in ipairs(sys.list("/sys/class/hidraw")) do
    local base = "/sys/class/hidraw/" .. name .. "/device"
    local id = sys.read(base .. "/uevent")
    local interface = sys.read(base .. "/../bInterfaceNumber")
    if id and id:find("HID_ID=0003:000028DE:00001205", 1, true) and interface and interface:match("^%s*02") then
      return "/dev/" .. name
    end
  end
end

local function close()
  if fd then C.close(fd) end
  fd = nil
end

local function open(now)
  if fd or now < next_try then return end
  next_try = now + OPEN_GAP
  local path = find()
  if not path then return end
  local f = C.open(path, libc.O_RDONLY + O_NONBLOCK + libc.O_CLOEXEC)
  if f >= 0 then fd = f end
end

local function unit(raw)
  return math.max(-1, math.min(1, raw / 32767))
end

local function side(x, y)
  return {at = {x, -y}, x = {x, x}, y = {-y, -y}}
end

local function widen(s, x, y)
  s.at = {x, -y}
  s.x = {math.min(s.x[1], x), math.max(s.x[2], x)}
  s.y = {math.min(s.y[1], -y), math.max(s.y[2], -y)}
end

function M.reset()
  close()
  state = nil
  next_try = 0
end

-- Takes every report waiting; true when a stick moved. State: {left = stick, right = stick}, each with its position
-- `at` and the farthest points reached `x` and `y`, -1..1 with y positive down.
function M.poll(now)
  open(now)
  if not fd then return false end
  local changed = false
  while true do
    local n = tonumber(C.read(fd, buf, REPORT))
    if n == REPORT and buf[2] == REPORT_INPUT then
      local v = ffi.cast("int16_t *", buf + STICKS_AT)
      local lx, ly, rx, ry = unit(v[0]), unit(v[1]), unit(v[2]), unit(v[3])
      if state then
        widen(state.left, lx, ly)
        widen(state.right, rx, ry)
      else
        state = {left = side(lx, ly), right = side(rx, ry)}
      end
      changed = true
    elseif n < 0 then
      -- InputPlumber restarted: the node is gone.
      if ffi.errno() ~= EAGAIN then close() end
      break
    else
      break
    end
  end
  return changed
end

function M.state() return state end

function M.live() return fd ~= nil end

-- Each of the four directions of one stick, true once the stick has reached it.
function M.edges(s)
  return {left = s.x[1] <= -EDGE, right = s.x[2] >= EDGE, up = s.y[1] <= -EDGE, down = s.y[2] >= EDGE}
end

return M
