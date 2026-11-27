-- SPDX-License-Identifier: GPL-3.0-or-later
-- Run as `luajit pads.lua <bottom touchscreen event device>` while the Trackpads page is shown. Reads that device
-- without taking it from gamescope and turns fingers on the two pads (padgeom.lua) into a uinput touchscreen named
-- "DuoDeck Touchpads". InputPlumber hands that device to the Steam Deck controller it presents: slot 0 is the left
-- trackpad, slot 1 the right one, BTN_0 and BTN_1 their clicks.
-- Prints "ready" or "error <reason>", then "<L|R> <1|0>" whenever a pad's click goes down or up.
-- Stop it with SIGTERM: it lifts its fingers and releases its clicks before the device goes away.
local ffi = require("ffi")
local bit = require("bit")
package.path = (arg[0]:match("^(.*/)") or "./") .. "?.lua;" .. package.path
local geom = require("padgeom")

ffi.cdef([[
typedef struct { long sec, usec; uint16_t type, code; int32_t value; } dd_event;
typedef struct { int32_t value, minimum, maximum, fuzz, flat, resolution; } dd_absinfo;
typedef struct { uint16_t bustype, vendor, product, version; char name[80]; uint32_t ff_effects_max; } dd_setup;
typedef struct { uint16_t code; dd_absinfo absinfo; } dd_abs_setup;
typedef struct { int fd; short events, revents; } dd_pollfd;
typedef struct { long sec, nsec; } dd_timespec;
int open(const char *path, int flags, ...);
int close(int fd);
long read(int fd, void *buf, size_t n);
long write(int fd, const void *buf, size_t n);
int ioctl(int fd, unsigned long request, ...);
int poll(dd_pollfd *fds, unsigned long n, int timeout);
int clock_gettime(int clock, dd_timespec *ts);
int sigemptyset(void *set);
int sigaddset(void *set, int sig);
int sigprocmask(int how, const void *set, void *old);
int signalfd(int fd, const void *mask, int flags);
int prctl(int option, unsigned long arg, ...);
]])

local C = ffi.C
local O_RDONLY, O_WRONLY, O_NONBLOCK, O_CLOEXEC = 0, 1, 0x800, 0x80000
local EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
local SYN_REPORT, SYN_DROPPED = 0, 3
local ABS_MT_SLOT, ABS_MT_POSITION_X, ABS_MT_POSITION_Y, ABS_MT_TRACKING_ID = 0x2f, 0x35, 0x36, 0x39
local BTN_0, BTN_1, BTN_TOUCH = 0x100, 0x101, 0x14a
local INPUT_PROP_DIRECT, BUS_VIRTUAL = 1, 6
local UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_ABSBIT, UI_SET_PROPBIT = 0x40045564, 0x40045565, 0x40045567, 0x4004556E
local UI_DEV_SETUP, UI_ABS_SETUP, UI_DEV_CREATE = 0x405C5503, 0x401C5504, 0x5501
local EVIOCGABS = 0x80184540
local POLLIN, SIG_BLOCK, PR_SET_PDEATHSIG = 1, 0, 1
local SIGHUP, SIGINT, SIGPIPE, SIGTERM = 1, 2, 13, 15
local OUT_MAX = 65535
-- InputPlumber opens the new device a moment after it appears; a touch sent before then would be lost or, worse,
-- land in the wrong slot.
local SETTLE = 0.8

io.stdout:setvbuf("line")

local function say(line)
  return io.stdout:write(line, "\n") ~= nil
end

local function fail(reason)
  say("error " .. reason)
  os.exit(1)
end

local ts = ffi.new("dd_timespec")
local function now()
  C.clock_gettime(1, ts)
  return tonumber(ts.sec) + tonumber(ts.nsec) / 1e9
end

local function int(v)
  return ffi.cast("int", v)
end

-- Signals arrive through a descriptor so the loop can clean up; a write to a closed stdout fails instead of killing.
local mask = ffi.new("char[128]")
C.sigemptyset(mask)
for _, s in ipairs({SIGHUP, SIGINT, SIGPIPE, SIGTERM}) do C.sigaddset(mask, s) end
C.sigprocmask(SIG_BLOCK, mask, nil)
local sigfd = C.signalfd(-1, mask, O_NONBLOCK + O_CLOEXEC)
C.prctl(PR_SET_PDEATHSIG, SIGTERM)

local src = C.open(arg[1] or "", O_RDONLY + O_NONBLOCK + O_CLOEXEC)
if src < 0 then fail("cannot open " .. tostring(arg[1])) end
local info = ffi.new("dd_absinfo")
local function abs_max(code)
  if C.ioctl(src, EVIOCGABS + code, info) ~= 0 then fail("not a multi-touch device: " .. arg[1]) end
  return info.maximum, info.value
end
local x_max = abs_max(ABS_MT_POSITION_X)
local y_max = abs_max(ABS_MT_POSITION_Y)
local last_slot, first_slot = abs_max(ABS_MT_SLOT)

-- A slot keeps its values between touches and the kernel sends only changes, so a finger that lands on the same row
-- or column as the slot's last one brings no X or Y. Start from the values the slots hold now.
local nslots = math.min(tonumber(last_slot) + 1, 16)
local slot_vals = ffi.new("int32_t[17]")
local function slot_values(code, scale)
  slot_vals[0] = code
  local size = (nslots + 1) * 4
  if C.ioctl(src, 0x8000450A + size * 0x10000, slot_vals) ~= 0 then return {} end
  local t = {}
  for s = 0, nslots - 1 do t[s] = slot_vals[s + 1] * scale end
  return t
end
local start_x = slot_values(ABS_MT_POSITION_X, 640 / (x_max + 1))
local start_y = slot_values(ABS_MT_POSITION_Y, 480 / (y_max + 1))

local out = C.open("/dev/uinput", O_WRONLY + O_NONBLOCK + O_CLOEXEC)
if out < 0 then fail("cannot open /dev/uinput") end
local function must(rc, what)
  if rc ~= 0 then fail(what .. " failed (errno " .. ffi.errno() .. ")") end
end
for _, ev in ipairs({EV_SYN, EV_KEY, EV_ABS}) do must(C.ioctl(out, UI_SET_EVBIT, int(ev)), "UI_SET_EVBIT") end
-- BTN_TOUCH is only declared, so udev calls the device a touchscreen; it is never sent. InputPlumber's touchscreen
-- source forgets the current slot on BTN_TOUCH 0.
for _, key in ipairs({BTN_TOUCH, BTN_0, BTN_1}) do must(C.ioctl(out, UI_SET_KEYBIT, int(key)), "UI_SET_KEYBIT") end
must(C.ioctl(out, UI_SET_PROPBIT, int(INPUT_PROP_DIRECT)), "UI_SET_PROPBIT")
local abs = ffi.new("dd_abs_setup")
for _, a in ipairs({{ABS_MT_SLOT, 1}, {ABS_MT_TRACKING_ID, 65535}, {ABS_MT_POSITION_X, OUT_MAX}, {ABS_MT_POSITION_Y, OUT_MAX}}) do
  must(C.ioctl(out, UI_SET_ABSBIT, int(a[1])), "UI_SET_ABSBIT")
  ffi.fill(abs, ffi.sizeof(abs))
  abs.code, abs.absinfo.maximum = a[1], a[2]
  must(C.ioctl(out, UI_ABS_SETUP, abs), "UI_ABS_SETUP")
end
local setup = ffi.new("dd_setup")
setup.bustype, setup.vendor, setup.product, setup.version = BUS_VIRTUAL, 0, 0, 1
ffi.copy(setup.name, "DuoDeck Touchpads")
must(C.ioctl(out, UI_DEV_SETUP, setup), "UI_DEV_SETUP")
must(C.ioctl(out, UI_DEV_CREATE), "UI_DEV_CREATE")
local start = now()

local queue, nq = ffi.new("dd_event[64]"), 0
local function emit(type_, code, value)
  queue[nq].type, queue[nq].code, queue[nq].value = type_, code, value
  nq = nq + 1
end
local function flush()
  if nq == 0 then return end
  emit(EV_SYN, SYN_REPORT, 0)
  C.write(out, queue, nq * ffi.sizeof("dd_event"))
  nq = 0
end

local function new_pad(name, slot, rect, btn)
  return {name = name, slot = slot, r = rect, btn = btn, tid = slot * 1000}
end
local pads = {L = new_pad("L", 0, geom.left, BTN_0), R = new_pad("R", 1, geom.right, BTN_1)}
local alive = true

local function set_press(p, on)
  if (p.pressed or false) == on then return end
  p.pressed = on
  emit(EV_KEY, p.btn, on and 1 or 0)
  if not say(p.name .. (on and " 1" or " 0")) then alive = false end
end

local function clamp(v)
  return math.max(0, math.min(OUT_MAX, math.floor(v * OUT_MAX + 0.5)))
end

local function send_pos(p, x, y, first)
  local ox, oy = clamp((x - p.r.x) / p.r.w), clamp((y - p.r.y) / p.r.h)
  emit(EV_ABS, ABS_MT_SLOT, p.slot)
  if first then
    p.tid = p.tid % 65535 + 1
    emit(EV_ABS, ABS_MT_TRACKING_ID, p.tid)
    -- The kernel drops a value equal to the slot's last one, and InputPlumber needs a position to count a touch.
    if ox == p.ox and oy == p.oy then ox = ox < OUT_MAX and ox + 1 or ox - 1 end
  end
  if ox ~= p.ox then emit(EV_ABS, ABS_MT_POSITION_X, ox) end
  if oy ~= p.oy then emit(EV_ABS, ABS_MT_POSITION_Y, oy) end
  p.ox, p.oy, p.touching = ox, oy, true
end

local function lift(p)
  if not p.touching then return end
  emit(EV_ABS, ABS_MT_SLOT, p.slot)
  emit(EV_ABS, ABS_MT_TRACKING_ID, -1)
  p.touching = false
end

local function end_click(p)
  set_press(p, false)
  lift(p)
  p.click_until = nil
  flush()
end

local function finger_down(f, t)
  if f.y >= geom.strip or t - start < SETTLE then return end
  local p = f.x < geom.split and pads.L or pads.R
  if p.finger then return end
  if p.click_until then end_click(p) end
  f.pad, p.finger = p, f
  p.down_t, p.sx, p.sy, p.travel = t, f.x, f.y, 0
  send_pos(p, f.x, f.y, true)
  if p.last_tap and t - p.last_tap < geom.again_time then
    p.drag = true
    set_press(p, true)
  end
end

local function finger_move(f)
  local p = f.pad
  p.travel = math.max(p.travel, math.sqrt((f.x - p.sx) ^ 2 + (f.y - p.sy) ^ 2))
  send_pos(p, f.x, f.y, false)
end

local function finger_up(f, t)
  local p = f.pad
  f.pad, p.finger = nil, nil
  if p.drag then
    p.drag, p.last_tap = false, nil
    set_press(p, false)
    lift(p)
  elseif t - p.down_t < geom.tap_time and p.travel < geom.tap_move then
    set_press(p, true)
    p.click_until, p.last_tap = t + geom.click_time, t
  else
    p.last_tap = nil
    lift(p)
  end
end

-- Fingers on the bottom screen by its own slot numbers.
local fingers, slot, dropped = {}, first_slot, false
local function finger(s)
  local f = fingers[s]
  if not f then
    f = {x = start_x[s], y = start_y[s]}
    fingers[s] = f
  end
  return f
end

local function frame(t)
  for _, f in pairs(fingers) do
    if f.up and f.pad then finger_up(f, t) end
    if f.new and f.x and f.y then
      finger_down(f, t)
    elseif f.moved and f.pad then
      finger_move(f)
    end
    if f.up and not f.new then f.active = false end
    f.up, f.new, f.moved = false, false, false
  end
  flush()
end

local function forget_all(t)
  for _, f in pairs(fingers) do
    if f.pad then finger_up(f, t) end
    f.active = false
  end
  for _, p in pairs(pads) do
    if p.click_until then end_click(p) end
  end
  flush()
end

local function handle(ev, t)
  local type_, code, value = ev.type, ev.code, ev.value
  if dropped then
    if type_ == EV_SYN and code == SYN_REPORT then dropped = false end
    return
  end
  if type_ == EV_ABS then
    if code == ABS_MT_SLOT then
      slot = value
    elseif code == ABS_MT_TRACKING_ID then
      local f = finger(slot)
      if value < 0 then
        f.up = f.active
      else
        f.up = f.up or f.active
        f.new, f.active = true, true
      end
    elseif (code == ABS_MT_POSITION_X or code == ABS_MT_POSITION_Y) then
      local f = finger(slot)
      if code == ABS_MT_POSITION_X then
        f.x = value * 640 / (x_max + 1)
      else
        f.y = value * 480 / (y_max + 1)
      end
      f.moved = f.active
    end
  elseif type_ == EV_SYN then
    if code == SYN_REPORT then
      frame(t)
    elseif code == SYN_DROPPED then
      forget_all(t)
      dropped = true
    end
  end
end

local function shutdown()
  for _, p in pairs(pads) do
    set_press(p, false)
    lift(p)
  end
  flush()
  -- The kernel discards events InputPlumber has not read yet once the device is gone.
  C.poll(nil, 0, 100)
  os.exit(0)
end

if not say("ready") then shutdown() end
local fds = ffi.new("dd_pollfd[2]")
fds[0].fd, fds[0].events = src, POLLIN
fds[1].fd, fds[1].events = sigfd, POLLIN
local evs = ffi.new("dd_event[32]")
local evsize = ffi.sizeof("dd_event")

while alive do
  local t = now()
  local wait = -1
  for _, p in pairs(pads) do
    if p.click_until then
      if t >= p.click_until then
        end_click(p)
      else
        local ms = math.ceil((p.click_until - t) * 1000)
        wait = wait < 0 and ms or math.min(wait, ms)
      end
    end
  end
  C.poll(fds, 2, wait)
  if fds[1].revents ~= 0 then break end
  if bit.band(fds[0].revents, POLLIN) == 0 and fds[0].revents ~= 0 then
    say("error touch device gone")
    break
  end
  while true do
    local n = tonumber(C.read(src, evs, 32 * evsize))
    if n <= 0 then break end
    t = now()
    for i = 0, n / evsize - 1 do handle(evs[i], t) end
  end
end
shutdown()
