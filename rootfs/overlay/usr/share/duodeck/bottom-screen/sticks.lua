-- SPDX-License-Identifier: GPL-3.0-or-later
-- The sticks as InputPlumber reports them, after its calibration and filter, while their input is held from Steam and
-- the game. hold(true) sets the gamepad's intercept mode to Always: InputPlumber then sends every input of the
-- composite device to its DBus target only, which emits each stick axis as an InputEvent signal ("left_stick_x" ...,
-- -1..1, y positive down). hold(false) sets it back to None. InputPlumber also ends the intercept itself when this
-- process leaves the bus, so a crash cannot leave the gamepad held.
local ffi = require("ffi")
local sdbus = require("sdbus")

local IP = "org.shadowblip.InputPlumber"
local ROOT = "/org/shadowblip/InputPlumber"
local COMPOSITE = "org.shadowblip.Input.CompositeDevice"
local PROPERTIES = "org.freedesktop.DBus.Properties"
local INTERCEPT_NONE, INTERCEPT_ALWAYS = 0, 2
local RETRY, REPLY_WAIT, FAIL_AFTER = 0.5, 2, 3
-- The edge, split in sectors centred on 0, 1/SECTORS, ... of a turn from +x towards +y.
local SECTORS = 32
-- A sector whose farthest point reaches this radius counts as reached: full deflection is clamped to 1.
local EDGE = 0.98

local M = {SECTORS = SECTORS, EDGE = EDGE}

local bus
local held = false -- every composite device has confirmed the intercept
local devices = {} -- composite device paths
local pending = {} -- cookie -> what the reply is for
local next_try, asked_at, wanted_since = 0, 0, nil
local failure
local state = nil
local pairs_x = {} -- the x of each stick waiting for its y

local function sector(x, y)
  return math.floor((math.atan2(y, x) / (2 * math.pi)) * SECTORS + 0.5) % SECTORS + 1
end

local function new_stick()
  local reach = {}
  for i = 1, SECTORS do reach[i] = 0 end
  return {at = {0, 0}, reach = reach}
end

-- Records a point: the dot moves there and the edge sector it points at keeps the farthest radius reached.
local function point(s, x, y)
  local r = math.sqrt(x * x + y * y)
  if r > 1 then x, y, r = x / r, y / r, 1 end
  s.at = {x, y}
  local i = sector(x, y)
  if r > s.reach[i] then s.reach[i] = r end
end
M.point = point
M.new_stick = new_stick

local function send_intercept(mode)
  for _, path in ipairs(devices) do
    local cookie = bus:call(IP, path, PROPERTIES, "Set", "ssv", COMPOSITE, "InterceptMode", "u", ffi.new("uint32_t", mode))
    if cookie and mode ~= INTERCEPT_NONE then pending[cookie] = path end
  end
end

local function ask(now)
  pending, held = {}, false
  asked_at, next_try = now, now + REPLY_WAIT
  local cookie = bus:call(IP, ROOT, "org.freedesktop.DBus.Introspectable", "Introspect")
  if cookie then pending[cookie] = "introspect" end
end

local function on_reply(kind, msg, cookie, err_name, err_message, now)
  local what = pending[cookie]
  if not what then return end
  pending[cookie] = nil
  if kind == sdbus.ERROR then
    failure = err_message ~= "" and err_message or err_name
    pending, next_try = {}, now + RETRY
  elseif what == "introspect" then
    devices = {}
    for name in (msg:read_string() or ""):gmatch('<node name="(CompositeDevice%d+)"') do
      devices[#devices + 1] = ROOT .. "/" .. name
    end
    if #devices == 0 then
      failure, next_try = "InputPlumber has no gamepad", now + RETRY
      return
    end
    send_intercept(INTERCEPT_ALWAYS)
  elseif next(pending) == nil then
    held, failure = true, nil
  end
end

local function on_signal(msg, iface, member, now)
  if iface == "org.shadowblip.Input.DBusDevice" and member == "InputEvent" then
    local name, value = msg:read_string_double()
    local side, axis = (name or ""):match("^(%a+)_stick_([xy])$")
    if not side or (side ~= "left" and side ~= "right") then return false end
    state = state or {left = new_stick(), right = new_stick()}
    local s = state[side]
    -- InputPlumber sends a stick's x and then its y for each frame: a point is recorded once both are known, so a
    -- half-updated position never counts as reached.
    if axis == "x" then
      pairs_x[side] = value
      s.at = {value, s.at[2]}
    else
      point(s, pairs_x[side] or s.at[1], value)
      pairs_x[side] = nil
    end
    return true
  elseif member == "NameOwnerChanged" then
    local name, _, new_owner = msg:read_three_strings()
    if name == IP then
      -- InputPlumber restarted (after a calibration): its new composite devices start without the intercept.
      held, pending, devices = false, {}, {}
      next_try = (new_owner and new_owner ~= "") and now or math.huge
      wanted_since = now
    end
  end
  return false
end

local function connect(now)
  local err
  bus, err = sdbus.open()
  if not bus then
    failure = err
    return false
  end
  bus:match("type='signal',interface='org.shadowblip.Input.DBusDevice',member='InputEvent',path_namespace='" .. ROOT .. "/devices/target'")
  bus:match("type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='" .. IP .. "'")
  ask(now)
  return true
end

local function release()
  if not bus then return end
  if next(devices) then send_intercept(INTERCEPT_NONE) end
  bus:close()
  bus, held, devices, pending, pairs_x = nil, false, {}, {}, {}
  wanted_since, failure = nil, nil
end

-- Holds the sticks' and buttons' input from Steam and the game while `on`, and returns it when not. Call every tick.
function M.hold(on, now)
  if not on then return release() end
  wanted_since = wanted_since or now
  if not bus and not connect(now) then return end
  if not held and next_try ~= math.huge and now >= next_try then ask(now) end
end

-- Takes every waiting signal and reply; true when a stick moved. State: {left = stick, right = stick}, each with its
-- position `at` (-1..1, y positive down, inside the unit circle) and `reach`, the farthest radius reached in each of
-- SECTORS edge sectors.
function M.poll(now)
  if not bus then return false end
  local moved = false
  local alive = bus:process(function(kind, msg, a, b, c)
    if kind == sdbus.SIGNAL then
      if on_signal(msg, a, b, now) then moved = true end
    else
      on_reply(kind, msg, a, b, c, now)
    end
  end)
  if not alive then
    bus:close()
    bus, held, devices, pending = nil, false, {}, {}
  end
  return moved
end

function M.state() return state end

function M.reset()
  state, pairs_x = nil, {}
end

-- Nil while the input is held or still being asked for; a reason once holding it has failed for a while.
function M.failure(now)
  if held or not wanted_since or now - wanted_since < FAIL_AFTER then return nil end
  return failure or "InputPlumber did not answer"
end

function M.held() return held end

-- For each edge sector of one stick, true once the stick has reached it.
function M.edges(s)
  local out = {}
  for i = 1, #s.reach do out[i] = s.reach[i] >= EDGE end
  return out
end

return M
