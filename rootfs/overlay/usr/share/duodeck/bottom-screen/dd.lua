-- SPDX-License-Identifier: GPL-3.0-or-later
-- The DuoDeck page's behaviour; nothing here draws.
local json = require("json")
local settings = require("settings")
local keyboard = require("keyboard")

local D = {}

local api
local S
local LANE = "dd"
local ART_LANE = "art"
local COMP_LANE = "comp"
local UPD_LANE = "upd"
local CLI = "duodeck-emulators --json "
local COMP = "nice -n 19 duodeck-components --json "
local OVERVIEW_GAP, JOBS_GAP = 30, 3
local SLOP = 10

-- The artwork state is read once shortly after the app starts, so the page knows it by the time it is first shown.
local ART_PREFETCH = 5
local due = {overview = 0, jobs = 0, art = ART_PREFETCH, comp = 0, comp_jobs = 0, upd = 0}
local prefetched = false
local last_jobs_seen = {}

function D.init(a)
  api, S = a, a.S
  D.PAGE = a.page
  S.dd = {scroll = 0, vel = 0, jobs = {}, busy = {}, checking = false, comp_jobs = {}, comp_open = {}}
end

local function dirty() api.dirty() end

local function layout() return settings.layout(S) end

local function clamp_scroll(v)
  return math.max(0, math.min(settings.max_scroll(S), v))
end

local function refresh_components(now, net)
  due.comp = now + OVERVIEW_GAP
  api.run(COMP .. "overview" .. (net and " --refresh" or ""), function(out)
    local data, d = out and json.decode(out), S.dd
    if data and data.ok and data.kinds then
      d.comp, d.comp_error = {kinds = data.kinds, restart = data.steam_restart_needed}, nil
    elseif not d.comp then
      d.comp_error = "The component manager did not answer."
    end
    dirty()
  end, COMP_LANE)
end

local function poll_components(now)
  due.comp_jobs = now + JOBS_GAP
  api.run(COMP .. "jobs", function(out)
    local data = out and json.decode(out)
    if not data or not data.jobs then return end
    local d, latest, running = S.dd, {}, false
    for _, j in ipairs(data.jobs) do
      local a = j.argv or {}
      local key = a[1] == "install" and a[2] and a[3] and a[2] .. "/" .. a[3]
      if key and (not latest[key] or (j.started or 0) > (latest[key].started or 0)) then latest[key] = j end
    end
    for key, j in pairs(latest) do
      local was = d.comp_jobs[key]
      if j.state == "starting" then j.state = "running" end
      if j.state == "running" then
        running = true
        j.elapsed = j.started and math.max(0, os.time() - j.started)
      elseif was and was.state == "running" then
        api.toast(j.state == "done" and "Installed" or "Install failed")
        refresh_components(api.now())
      end
    end
    d.comp_jobs, d.comp_running = latest, running
    dirty()
  end, COMP_LANE)
end

local function refresh_update(now)
  local u = S.dd.upd
  local busy = u and (u.state == "checking" or u.state == "downloading" or u.state == "preparing")
  due.upd = now + (busy and 1 or 5)
  api.run("duodeck-update status", function(out)
    local data = out and json.decode(out)
    if data and data.state then
      S.dd.upd = data
      dirty()
    end
  end, UPD_LANE)
end

local function update_request(words)
  api.run("duodeck-update request " .. words, function() due.upd = 0 end, UPD_LANE)
end

local function safe_id(id)
  return type(id) == "string" and id:match("^[%w_-]+$") ~= nil
end

local function emulator(id)
  for _, e in ipairs(S.dd.emu and S.dd.emu.list or {}) do
    if e.emulator == id then return e end
  end
end

local function read_overview(out, quiet)
  local d = S.dd
  local data = out and json.decode(out)
  if data and data.ok and data.emulators then
    d.emu = {list = data.emulators, free_bytes = data.free_bytes}
    d.emu_error = nil
  elseif not d.emu then
    d.emu_error = "The emulator manager did not answer."
  elseif not quiet then
    api.toast("The emulator manager did not answer")
  end
  d.checking = false
  dirty()
end

local function refresh_overview(now, net)
  due.overview = now + OVERVIEW_GAP
  if S.dd.checking and not net then return end
  if net then S.dd.checking = true end
  dirty()
  api.run(CLI .. "overview" .. (net and " --refresh" or ""), function(out)
    read_overview(out)
    if net and S.dd.emu then api.toast("Checked for updates") end
  end, LANE)
end

local function read_jobs(out, now)
  local data = out and json.decode(out)
  if not data or not data.jobs then return end
  local latest = {}
  for _, j in ipairs(data.jobs) do
    local a = j.argv or {}
    if a[1] == "install" and a[2] and (not latest[a[2]] or (j.started or 0) > (latest[a[2]].started or 0)) then latest[a[2]] = j end
  end
  local d = S.dd
  local any = false
  for id, j in pairs(latest) do
    local mine = {job = j.job, state = j.state, phase = j.phase, done = j.done, total = j.total, error = j.error, started = j.started}
    mine.elapsed = j.state == "running" and j.started and math.max(0, os.time() - j.started) or nil
    d.jobs[id] = mine
    if j.state == "running" then any = true end
    local was = last_jobs_seen[id]
    if was == "running" and j.state ~= "running" then
      local e = emulator(id)
      api.toast(j.state == "done" and ((e and e.name or id) .. " installed") or ((e and e.name or id) .. " install failed"))
      refresh_overview(now)
    end
    last_jobs_seen[id] = j.state
  end
  d.jobs_running = any
  dirty()
end

local function poll_jobs(now)
  due.jobs = now + JOBS_GAP
  api.run(CLI .. "status", function(out) read_jobs(out, api.now()) end, LANE)
end

local function refresh_art(now)
  due.art = now + OVERVIEW_GAP
  api.run("nice -n 19 duodeck-artwork --json status", function(out)
    local data = out and json.decode(out)
    if data and data.sources then
      S.dd.art = data
      dirty()
    end
  end, ART_LANE)
end

local function save_field(key, text)
  local name = "artwork-value"
  local dir = love.filesystem.getSaveDirectory()
  local path = dir .. "/" .. name
  -- created private before the value is written; an empty value clears the setting
  api.run("umask 077; chmod 700 '" .. dir .. "'; : > '" .. path .. "'", function()
    if not love.filesystem.write(name, text) then return api.toast("Could not save") end
    api.run("duodeck-artwork --json set " .. key .. " < '" .. path .. "'; rm -f '" .. path .. "'", function(out)
      local r = out and json.decode(out)
      api.toast(r and r.ok and (text == "" and "Cleared" or "Saved") or "Could not save")
      local art = S.dd.art
      if r and r.ok and art and art.has then
        for _, f in ipairs(settings.art_fields) do
          if f.key == key then art.has[f.has] = text ~= "" end
        end
      end
      refresh_art(api.now())
    end, ART_LANE)
  end, LANE)
end

function D.enter(now)
  S.dd.focus = nil
  due.overview, due.jobs, due.art, due.comp, due.comp_jobs, due.upd = 0, 0, 0, 0, 0, 0
  dirty()
end

function D.leave()
  local d = S.dd
  keyboard.close()
  d.t, d.vel, d.focus, d.upd_confirm = nil, 0, nil, nil
  S.pressed = nil
end

function D.animating()
  local d = S.dd
  return keyboard.animating() or d.t ~= nil and d.t.moved or math.abs(d.vel) > 0
end

function D.keyboard_open() return keyboard.open end

function D.textinput(text)
  keyboard.textinput(text)
  dirty()
end

local function ensure_visible(L, t)
  local d = S.dd
  local first, last = L.targets[1], L.targets[#L.targets]
  if t == first then
    d.scroll = 0
  elseif t == last then
    d.scroll = clamp_scroll(L.height)
  elseif t.y - 16 < d.scroll then
    d.scroll = clamp_scroll(t.y - 16)
  elseif t.y + t.h + 16 > d.scroll + settings.view_h then
    d.scroll = clamp_scroll(t.y + t.h + 16 - settings.view_h)
  end
end

local function act(id, now)
  local d = S.dd
  local kind, arg = id:match("^(%a+):?(.*)$")
  if kind == "upd" then
    local u = d.upd
    if not u then return end
    if arg == "channel" then
      local to = u.channel == "prerelease" and "stable" or "prerelease"
      u.channel, u.state = to, "checking"
      api.sfx(to == "prerelease" and "toggle_on" or "toggle_off")
      update_request("channel " .. to)
    elseif arg == "restart" and not d.upd_confirm then
      api.sfx("activate")
      d.upd_confirm = now + 4
    elseif arg == "restart" or arg == "check" or arg == "download" or arg == "cancel" then
      api.sfx("activate")
      d.upd_confirm = nil
      if arg == "check" then u.state = "checking" end
      if arg == "download" then u.state, u.done, u.total = "downloading", 0, 0 end
      update_request(arg)
    end
  elseif kind == "check" then
    api.sfx("activate")
    refresh_overview(now, true)
    refresh_components(now, true)
  elseif kind == "fetch" then
    api.sfx("activate")
    d.fetching = true
    api.run("duodeck-artwork --json fetch", function(out)
      local r = out and json.decode(out)
      api.toast(r and r.ok and "Fetching artwork in the background" or "Could not start the artwork job")
      d.fetching = false
      dirty()
    end, LANE)
  elseif kind == "field" then
    for _, f in ipairs(settings.art_fields) do
      if f.key == arg then
        api.sfx("activate")
        keyboard.start({title = f.name, secret = f.secret, hint = f.hint, on_done = function(text)
          save_field(f.key, text)
        end})
      end
    end
  elseif kind == "kind" then
    api.sfx("activate")
    d.comp_open[arg] = not d.comp_open[arg]
    d.scroll = clamp_scroll(d.scroll)
  elseif kind == "compauto" then
    for _, k in ipairs(d.comp and d.comp.kinds or {}) do
      if k.kind == arg then
        k.auto_update = not k.auto_update
        api.sfx(k.auto_update and "toggle_on" or "toggle_off")
        api.run(COMP .. "config auto_update." .. arg .. " " .. (k.auto_update and "on" or "off"), function()
          refresh_components(api.now())
        end, COMP_LANE)
      end
    end
  elseif kind == "get" or kind == "drop" then
    local comp, version = arg:match("^([%w_-]+)/([%w_.-]+)$")
    if not comp or d.busy[arg] then return end
    api.sfx("activate")
    d.busy[arg] = true
    local args = comp .. " " .. version
    if kind == "get" then
      d.comp_jobs[arg] = {state = "running", phase = "start", done = 0, total = 0, started = os.time()}
      d.comp_running = true
      args = "install " .. args .. " --background"
    else
      args = "remove " .. args
    end
    api.run(COMP .. args, function(out)
      local r = out and json.decode(out)
      d.busy[arg] = nil
      if not (r and r.ok) then
        api.toast(r and r.error and r.error.code == "in_use" and "A game uses it" or "Could not " .. (kind == "get" and "install" or "remove") .. " it")
      end
      if kind == "get" then poll_components(api.now()) else refresh_components(api.now()) end
      dirty()
    end, COMP_LANE)
  elseif not safe_id(arg) then
    return
  elseif kind == "update" then
    local e = emulator(arg)
    if not e then return end
    api.sfx("activate")
    d.jobs[arg] = {state = "running", phase = "start", done = 0, total = 0, started = os.time()}
    d.jobs_running = true
    api.run(CLI .. "install " .. arg .. " latest --background", function(out)
      local r = out and json.decode(out)
      if r and r.ok and r.job then
        d.jobs[arg].job = r.job
        poll_jobs(api.now())
      else
        d.jobs[arg] = nil
        api.toast("Could not start the install")
      end
      dirty()
    end, LANE)
  elseif kind == "cancel" then
    local j = d.jobs[arg]
    if j and j.job and j.job:match("^[%d-]+$") then
      api.run(CLI .. "cancel " .. j.job, function() poll_jobs(api.now()) end, LANE)
      api.sfx("activate")
    end
  elseif kind == "rollback" then
    local e = emulator(arg)
    d.busy[arg] = true
    api.sfx("activate")
    api.run(CLI .. "rollback " .. arg, function(out)
      d.busy[arg] = nil
      local r = out and json.decode(out)
      api.toast(r and r.ok and ((e and e.name or arg) .. " is back on " .. tostring(r.current)) or "Could not roll back")
      refresh_overview(api.now())
    end, LANE)
  elseif kind == "channel" then
    local e = emulator(arg)
    if not e or d.busy[arg] then return end
    local to = e.channel == "nightly" and "stable" or "nightly"
    e.channel = to
    d.busy[arg] = true
    api.sfx("activate")
    api.run(CLI .. "config channel." .. arg .. " " .. to, function(out)
      local r = out and json.decode(out)
      d.busy[arg] = nil
      api.toast(r and r.ok and ((e.name or arg) .. " follows the " .. to .. " channel") or "Could not change the channel")
      refresh_overview(api.now())
    end, LANE)
  elseif kind == "auto" then
    local e = emulator(arg)
    if not e then return end
    e.auto_update = not e.auto_update
    api.sfx(e.auto_update and "toggle_on" or "toggle_off")
    api.run("duodeck-emulators config auto_update." .. arg .. " " .. (e.auto_update and "on" or "off"), function()
      refresh_overview(api.now())
    end, LANE)
  end
  dirty()
end

function D.tick(now)
  local d = S.dd
  if not prefetched and now >= due.art then
    prefetched = true
    refresh_art(now)
  end
  if S.page == D.PAGE then
    if now >= due.overview and not api.busy(LANE) then refresh_overview(now) end
    if now >= due.jobs and (d.jobs_running or due.jobs == 0) and not api.busy(LANE) then poll_jobs(now) end
    if now >= due.comp and not api.busy(COMP_LANE) then refresh_components(now) end
    if now >= due.comp_jobs and (d.comp_running or due.comp_jobs == 0) and not api.busy(COMP_LANE) then poll_components(now) end
    if now >= due.art and not api.busy(ART_LANE) and not keyboard.open then refresh_art(now) end
    if now >= due.upd and not api.busy(UPD_LANE) then refresh_update(now) end
    if d.upd_confirm and now > d.upd_confirm then
      d.upd_confirm = nil
      dirty()
    end
    if keyboard.tick(now) then dirty() end
    if d.jobs_running then
      for _, j in pairs(d.jobs) do
        if j.state == "running" and j.started then j.elapsed = math.max(0, os.time() - j.started) end
      end
      if math.floor(now) ~= d.second then
        d.second = math.floor(now)
        dirty()
      end
    end
  end
  if not d.t and d.vel ~= 0 then
    local dt = math.min(0.05, now - (d.fling_at or now))
    d.fling_at = now
    local v = clamp_scroll(d.scroll + d.vel * dt)
    d.scroll = v
    d.vel = d.vel * math.exp(-dt * 4)
    if math.abs(d.vel) < 20 or v == 0 or v == settings.max_scroll(S) then d.vel = 0 end
    dirty()
  end
end

local function hit(L, x, y)
  local cy = y + S.dd.scroll
  for i = #L.targets, 1, -1 do
    local t = L.targets[i]
    local r = t.hit or t
    if x >= r.x and x < r.x + r.w and cy >= r.y and cy < r.y + r.h then return t end
  end
end

function D.press(touch, x, y)
  local d = S.dd
  if keyboard.open then
    keyboard.press(touch, x, y)
    return dirty()
  end
  if d.t then return end
  d.focus, d.vel = nil, 0
  local t = hit(layout(), x, y)
  d.t = {touch = touch, x0 = x, y0 = y, scroll0 = d.scroll, item = t and t.enabled and t.id or nil, samples = {{api.now(), y}}}
  S.pressed = d.t.item
  dirty()
end

function D.move(touch, x, y)
  local d = S.dd
  if keyboard.open then
    keyboard.move(touch, x, y)
    return dirty()
  end
  local t = d.t
  if not t or t.touch ~= touch then return end
  if not t.moved and math.abs(y - t.y0) > SLOP then
    t.moved = true
    S.pressed = nil
  end
  if t.moved then
    d.scroll = clamp_scroll(t.scroll0 + t.y0 - y)
    local s = t.samples
    s[#s + 1] = {api.now(), y}
    if #s > 6 then table.remove(s, 1) end
    dirty()
  end
end

function D.release(touch)
  local d = S.dd
  if keyboard.open then
    if keyboard.release(touch) then api.sfx("activate") end
    return dirty()
  end
  local t = d.t
  if not t or t.touch ~= touch then return end
  d.t = nil
  S.pressed = nil
  if t.moved then
    local s, now = t.samples, api.now()
    local first, last = s[1], s[#s]
    if now - last[1] < 0.08 and last[1] > first[1] then
      d.vel = -(last[2] - first[2]) / (last[1] - first[1])
      if math.abs(d.vel) < 80 then d.vel = 0 end
      d.fling_at = now
    end
  elseif t.item then
    act(t.item, api.now())
  end
  dirty()
end

function D.key(key, now)
  local d = S.dd
  if keyboard.open then
    keyboard.key(key)
    dirty()
    return true
  end
  local dirs = {up = "up", down = "down", left = "left", right = "right"}
  local L = layout()
  if dirs[key] then
    local from = d.focus
    if from then
      local found = false
      for _, t in ipairs(L.targets) do
        if t.id == from then found = true end
      end
      if not found then from = nil end
    end
    local to
    if from then
      to = settings.neighbour(L, from, dirs[key])
    else
      for _, t in ipairs(L.targets) do
        if t.enabled and t.y + t.h > d.scroll and not to then to = t.id end
      end
      to = to or settings.neighbour(L, nil, "down")
    end
    if not to then
      if key == "left" or key == "right" then return false end
      d.scroll = clamp_scroll(d.scroll + (key == "down" and 80 or -80))
      dirty()
      return true
    end
    d.focus = to
    for _, t in ipairs(L.targets) do
      if t.id == to then ensure_visible(L, t) end
    end
    api.sfx("slider_up")
    dirty()
    return true
  elseif key == "return" or key == "kpenter" or key == "space" then
    if d.focus then act(d.focus, now) end
    return true
  elseif key == "pageup" or key == "pagedown" then
    d.scroll = clamp_scroll(d.scroll + (key == "pagedown" and 1 or -1) * (settings.view_h - 48))
    dirty()
    return true
  end
  return false
end

return D
