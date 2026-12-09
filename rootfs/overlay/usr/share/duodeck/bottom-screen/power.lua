-- SPDX-License-Identifier: GPL-3.0-or-later
-- Power profiles: the one in force (duodeck-power) and switching.
local sys = require("sys")

local P = {}

local ACTIVE_GAP = 1

local api, S
local request, due_active = nil, 0

function P.init(a)
  api, S = a, a.S
  S.power = {profiles = sys.power_profiles(), active = sys.power_active()}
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
