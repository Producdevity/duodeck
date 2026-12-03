-- SPDX-License-Identifier: GPL-3.0-or-later
-- Power profiles: the one in force (duodeck-power), switching, and the watts each one was seen to draw.
local sys = require("sys")

local P = {}

-- Seconds a newly applied profile runs before its readings count.
local SETTLE = 20
local ACTIVE_GAP = 1
local WATTS_FILE = "power-watts"

local api, S
local request, due_active = nil, 0
local learn, learn_saved = {}, 0
local profile_since, profile_seen = 0, nil

function P.init(a)
  api, S = a, a.S
  S.power = {profiles = sys.power_profiles(), active = sys.power_active(), watts = {}}
  for id, w, n in (love.filesystem.read(WATTS_FILE) or ""):gmatch("(%S+) ([%d.]+) (%d+)") do
    learn[id] = {w = tonumber(w), n = tonumber(n)}
    S.power.watts[id] = tonumber(w)
  end
end

local function save_learned(now)
  if now - learn_saved < 60 then return end
  learn_saved = now
  local lines = {}
  for id, v in pairs(learn) do lines[#lines + 1] = string.format("%s %.3f %d", id, v.w, v.n) end
  love.filesystem.write(WATTS_FILE, table.concat(lines, "\n") .. "\n")
end

-- Only readings on the battery while a game runs count: on a charger the gauge shows what goes into the battery.
function P.sample(now)
  local p = S.power
  local id = sys.power_active() or p.active
  if id ~= profile_seen then profile_seen, profile_since = id, now end
  local b = S.battery
  if not (id and S.play and b and b.out and b.watts and now - profile_since >= SETTLE) then return end
  local v = learn[id] or {w = b.watts, n = 0}
  v.n = math.min(v.n + 1, 60)
  v.w = v.w + (b.watts - v.w) / v.n
  learn[id] = v
  p.watts[id] = v.w
  save_learned(now)
  api.dirty()
end

function P.choose(id, now)
  local p = S.power
  if id == p.active then return api.sfx("failed") end
  if not sys.power_request(id) then return api.toast("Cannot change the power profile") end
  p.active, request = id, {id = id, at = now}
  api.sfx("activate")
  api.dirty()
end

-- watching: the profile is on screen, so a change made elsewhere shows within ACTIVE_GAP.
function P.tick(now, watching)
  local p = S.power
  if request and now - request.at > 0.25 then
    local a = sys.power_active()
    if a == request.id then
      request = nil
    elseif now - request.at > 3 then
      request = nil
      p.active = a or p.active
      api.toast("The power profile did not change")
    end
    api.dirty()
  end
  if watching and not request and now >= due_active then
    due_active = now + ACTIVE_GAP
    local a = sys.power_active()
    if a and a ~= p.active then
      p.active = a
      api.dirty()
    end
  end
end

return P
