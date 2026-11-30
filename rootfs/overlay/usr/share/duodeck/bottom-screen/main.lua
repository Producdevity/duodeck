-- SPDX-License-Identifier: GPL-3.0-or-later
-- DuoDeck bottom-screen companion. Draws only when something on the shown page changed and sleeps between polls.
-- DUODECK_BOTTOM_SHOT=<dir> instead renders every page with invented data into <dir> and quits.
-- DUODECK_BOTTOM_LIVE=<dir> runs normally and also saves each drawn frame of the live data as <dir>/page<N>.png.
local ffi = require("ffi")
local ui = require("ui")
local sys = require("sys")
local pages = require("pages")
local sound = require("sound")
local dd = require("dd")

ffi.cdef([[
int ftok(const char *path, int id);
int msgget(int key, int flags);
]])

local lg = love.graphics
local SHOT_DIR = os.getenv("DUODECK_BOTTOM_SHOT")
local LIVE_DIR = os.getenv("DUODECK_BOTTOM_LIVE")
-- The loop sleeps IDLE_WAIT between polls. While a finger holds a button, drags a slider or rests on a trackpad it
-- wakes once per FRAME instead (the panel's refresh), so moves are drawn as they come. Waiting in SDL for the next
-- event instead cost more CPU, idle and while drawing, for no lower latency.
local IDLE_WAIT, FRAME = 0.05, 1 / 60
-- While a game has the focus the Trackpads page draws half as often: its frames took about 7 % of Balatro's frame rate
-- at 60 Hz. The pads reach Steam through InputPlumber either way; only the drawn dot follows the finger less closely.
local PADS_GAME_FRAME = 1 / 30
-- Shortest time between two system writes while a slider moves; the last value is always written when it stops.
-- Each backlight write runs a udev rule (70-duodeck-backlight.rules) and each volume change starts pactl.
local BRIGHT_GAP, VOL_GAP = 0.05, 0.2
local DIR = love.filesystem.getSource()

local S = {
  page = 1, clock = "", date = "", now_wall = os.time(), cpu = {}, temps = {}, downloads = {},
  overlay = {available = false}, fps = {state = "idle", ring = {}}, pads = {state = "off"}, touches = {},
}
local dirty = true
local scan = sys.scan()
local root = sys.steam_root()
local due = {clock = 0, slow = 0, fast = 0, vol = 0, dl = 0, events = 0}
local held, cpu_prev, ssid, ssid_at, dl_prev = nil, nil, nil, -1e9, {}
-- Commands run on lanes, each a thread of its own: "audio" for volume and mute, "main" for the rest.
local lanes, jobs, next_id = {}, {}, 0
local ui_sounds = true
local watch_chan = love.thread.getChannel("root_props")
local fps_chan = love.thread.getChannel("fps_out")
local fps_thread, fps_qid, fps_stop_sent, fps_last, qid_try = nil, nil, false, -1e9, -1e9
-- Without a frame for this long a game's frame rate is no longer the average of its last frames.
local FRAME_TIMEOUT = 2.5
local TRACKPADS, DUODECK = 6, 7
local pads_chan = love.thread.getChannel("pads_out")
local pads_thread, pads_stop_sent = nil, false
local events_chan = love.thread.getChannel("audio_events")
local events_thread, events_tried = nil, -1e9
-- Runs a command and passes each line of its output to a channel, then "exit".
local LINES_THREAD = [[
require("love.thread")
local proc = require("proc")
local cmd, name = ...
local out = love.thread.getChannel(name)
proc.lines(cmd, function(line) out:push(line) end)
out:push("exit")
]]

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local function put(key, value)
  if not same(S[key], value) then
    S[key] = value
    dirty = true
  end
end

local function toast(text)
  S.toast = {text = text, due = love.timer.getTime() + 3}
  dirty = true
end

local function run(cmd, fn, lane_name)
  lane_name = lane_name or "main"
  local lane = lanes[lane_name]
  if not lane then
    lane = {
      req = love.thread.getChannel("run_req_" .. lane_name), res = love.thread.getChannel("run_res_" .. lane_name),
      thread = love.thread.newThread("runner.lua"), pending = 0,
    }
    lane.thread:start("run_req_" .. lane_name, "run_res_" .. lane_name)
    lanes[lane_name] = lane
  end
  next_id = next_id + 1
  jobs[next_id] = fn or true
  lane.pending = lane.pending + 1
  lane.req:push({id = next_id, cmd = cmd})
end

local function busy(lane_name)
  return lanes[lane_name] ~= nil and lanes[lane_name].pending > 0
end

local function reap()
  for _, lane in pairs(lanes) do
    local r = lane.res:pop()
    while r do
      local fn = jobs[r.id]
      jobs[r.id] = nil
      lane.pending = lane.pending - 1
      if type(fn) == "function" then fn(r.out) end
      r = lane.res:pop()
    end
  end
end

-- Steam's UI sounds, unless Steam's own setting turns them off or the output is muted.
local function sfx(name)
  if ui_sounds and S.volume and not S.volume.muted then sound.play(name, root, love.timer.getTime()) end
end

local clock_minute, clock_24h = nil, false

local function clock_tick()
  local t = os.time()
  local minute = math.floor(t / 60)
  if minute ~= S.minute then
    S.minute = minute
    dirty = true
  end
  S.now_wall = t
  if minute ~= clock_minute then
    clock_minute = minute
    clock_24h = sys.clock_24h(root)
    ui_sounds = sys.ui_sounds(root)
  end
  put("clock", clock_24h and os.date("%H:%M", t) or (os.date("%I:%M %p", t):gsub("^0", "")))
  put("date", os.date("%A, %d %B", t))
end

local VOL_GET = "timeout 3 pactl get-sink-volume @DEFAULT_SINK@; timeout 3 pactl get-sink-mute @DEFAULT_SINK@"

-- A volume the user is setting: shown at once, sent to PipeWire at most every VOL_GAP seconds while a slider moves,
-- and once more when the change ends; the sound for it plays after that last change is applied.
local vol = {want = nil, sent = nil, at = -1e9, final = false, sound = nil}

local function refresh_volume(out)
  if out then
    if not vol.want then put("volume", sys.parse_volume(out)) end
  elseif not vol.want and not busy("audio") then
    run(VOL_GET, refresh_volume, "audio")
  end
end

local function vol_set(pct, final, snd)
  vol.want = math.max(0, math.min(100, pct))
  vol.final = vol.final or final
  vol.sound = snd or vol.sound
  if S.volume and S.volume.pct ~= vol.want then put("volume", {pct = vol.want, muted = S.volume.muted}) end
end

local function vol_pump(now)
  if not vol.want or busy("audio") then return end
  if not vol.final and (vol.want == vol.sent or now - vol.at < VOL_GAP) then return end
  local pct, final, snd = vol.want, vol.final, vol.sound
  vol.sent, vol.at = pct, now
  if final then vol.final, vol.sound = false, nil end
  local cmd = "timeout 3 pactl set-sink-volume @DEFAULT_SINK@ " .. pct .. "%"
  run(final and (cmd .. "; " .. VOL_GET) or cmd, function(out)
    if not final or vol.want ~= pct or vol.final then return end
    vol.want, vol.sent = nil, nil
    refresh_volume(out)
    if snd then sfx(snd) end
  end, "audio")
end

-- `pactl subscribe` reports every change of a sink or of the default sink, also those made by Steam or the volume
-- keys. Without it the volume is read every 10 s while it is shown. It gets SIGTERM when this process ends, however it
-- ends; it would otherwise outlive the app.
local function events_manage(now)
  local line = events_chan:pop()
  while line do
    if line == "exit" then
      events_thread = nil
    elseif line:find("on sink #", 1, true) or line:find("on server", 1, true) then
      due.events = math.min(due.events, now + 0.05)
    end
    line = events_chan:pop()
  end
  if now >= due.events then
    if vol.want or busy("audio") then
      due.events = now + 0.1
    else
      due.events = 1e18
      refresh_volume()
    end
  end
  if not events_thread and now - events_tried > 30 then
    events_tried = now
    events_thread = love.thread.newThread(LINES_THREAD)
    events_thread:start("exec setpriv --pdeathsig TERM pactl subscribe", "audio_events")
    due.events = now
  end
end

local BRIGHT_MIN = 0.05
local bright = {want = nil, at = -1e9}

local function bright_clamp(v, max)
  return math.max(math.max(1, math.ceil(max * BRIGHT_MIN)), math.min(max, math.floor(v + 0.5)))
end

local function bright_pump(now, final)
  if not bright.want or (not final and now - bright.at < BRIGHT_GAP) then return end
  local v = bright.want
  bright.want, bright.at = nil, now
  local b = sys.brightness(scan)
  if b and b.cur ~= v and not sys.set_brightness(scan, v) then toast("Brightness is read-only") end
end

local function read_brightness()
  if not bright.want and not (S.drag and S.drag.s.id == "bright") then put("bright", sys.brightness(scan)) end
end

local function refresh_overlay()
  put("overlay", sys.overlay())
end

-- One reading of the battery's power every 5 s for the Status page's graph: the last 5 minutes.
local function power_history(now)
  local b = S.battery
  if not (b and b.watts) then return end
  local h = S.power_hist or {}
  h[#h + 1] = b.watts
  if #h > 60 then table.remove(h, 1) end
  S.power_hist = h
  if S.page == 1 then dirty = true end
end

local function slow_sample(now)
  put("battery", sys.battery(scan))
  power_history(now)
  dd.sample_power(now)
  read_brightness()
  refresh_overlay()
  local w = sys.wifi()
  if w and S.page == 1 and now - ssid_at > 60 then
    ssid_at = now
    run("timeout 3 nmcli -t -f ACTIVE,SSID dev wifi 2>/dev/null; timeout 3 iwctl station " .. sys.quote(w.iface) .. " show 2>/dev/null", function(out)
      ssid = sys.parse_ssid(out)
      if S.wifi then put("wifi", {iface = S.wifi.iface, dbm = S.wifi.dbm, ssid = ssid}) end
    end)
  end
  if not w then ssid, ssid_at = nil, -1e9 end
  put("wifi", w and {iface = w.iface, dbm = w.dbm, ssid = ssid})
end

local function fast_sample()
  local cores = sys.cpu()
  if cpu_prev then
    local pct = {}
    for i, v in ipairs(cores) do
      local p = cpu_prev[i]
      local total = p and v.total - p.total or 0
      pct[i] = total > 0 and math.floor(100 * (v.busy - p.busy) / total + 0.5) or 0
    end
    put("cpu", pct)
  end
  cpu_prev = cores
  put("battery", sys.battery(scan))
  local mhz = sys.cpu_mhz(scan)
  put("cpu_mhz", mhz and math.floor(mhz))
  put("gpu", sys.gpu(scan))
  put("mem", sys.mem())
  put("temps", sys.temps(scan))
end

local function scan_downloads(now)
  local list = sys.downloads(root)
  for _, d in ipairs(list) do
    local p = dl_prev[d.id]
    if p and now > p.t and d.done >= p.done then d.rate = (d.done - p.done) / (now - p.t) end
    dl_prev[d.id] = {done = d.done, t = now}
  end
  table.sort(list, function(a, b) return a.state == "Downloading" and b.state ~= "Downloading" end)
  put("downloads", list)
end

-- Library art is up to 3840 px wide; the page shows it at most 640 px wide, so keep only a panel-sized copy.
local function load_art(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  local ok, img = pcall(function()
    local src = lg.newImage(love.image.newImageData(love.filesystem.newFileData(data, path:match("[^/]+$"))), {mipmaps = true})
    local w, h = src:getDimensions()
    if w <= 640 then return src end
    local scale = 640 / w
    src:setMipmapFilter("linear")
    local small = lg.newCanvas(640, math.max(1, math.floor(h * scale + 0.5)))
    lg.push("all")
    lg.setCanvas(small)
    lg.clear(0, 0, 0, 1)
    lg.draw(src, 0, 0, 0, scale, scale)
    lg.pop()
    src:release()
    return small
  end)
  collectgarbage()
  return ok and img or nil
end

-- 0 is no app and 769 is Steam's own interface.
local function focus_changed(line)
  local id = sys.parse_cardinals(line)[1]
  if not id or id == 0 or id == 769 then
    if S.play then
      if S.play.art then S.play.art:release() end
      S.play = nil
      dirty = true
    end
    return
  end
  if S.play and S.play.appid == id then return end
  if S.play and S.play.art then S.play.art:release() end
  local path = sys.find_art(root, id)
  S.play = {
    appid = id, name = sys.app_name(root, id) or (id >= 2 ^ 31 and "Non-Steam game" or ("App " .. id)),
    since = sys.game_since(id) or os.time(), art = path and load_art(path),
  }
  dirty = true
end

local function watch_poll()
  local line = watch_chan:pop()
  while line do
    if type(line) == "string" and line:find("^GAMESCOPE_FOCUSED_APP") then
      focus_changed(line)
    end
    line = watch_chan:pop()
  end
end

-- gamescope and mangoapp both call ftok("mangoapp", 65) in their working directory, which has no such file, so the
-- key is -1. This process runs from / for the same result.
local function find_queue(now)
  if now - qid_try < 3 then return end
  qid_try = now
  local key = ffi.C.ftok("mangoapp", 65)
  local id = ffi.C.msgget(key, 0)
  fps_qid = id >= 0 and id or nil
end

-- The rate comes from the newest frames that span about 3 s (at most 60), so a game that slows to a few frames a
-- second shows that rate within seconds, and one at 0.3 fps still has a value.
local function summarize(ring)
  local n, count, span = #ring, 0, 0
  for i = n, 1, -1 do
    span, count = span + ring[i], count + 1
    if count >= 60 or span >= 3000 then break end
  end
  local copy = {}
  for i = n - count + 1, n do copy[#copy + 1] = ring[i] end
  table.sort(copy)
  local avg = span / count
  return 1000 / avg, avg, copy[math.max(1, math.ceil(#copy * 0.95))]
end

local function fps_poll(now)
  local m = fps_chan:pop()
  while m do
    if m.gone then
      fps_qid = nil
    elseif m.frames then
      local ring = S.fps.ring
      for _, ms in ipairs(m.frames) do ring[#ring + 1] = ms end
      while #ring > 120 do table.remove(ring, 1) end
      fps_last = now
      S.fps.fps, S.fps.avg, S.fps.p95 = summarize(ring)
      dirty = true
    end
    m = fps_chan:pop()
  end
end

local function fps_manage(now)
  local want = S.page == 3 and not S.overlay.shown
  local running = fps_thread and fps_thread:isRunning()
  if want and not running then
    fps_stop_sent = false
    if not fps_qid then find_queue(now) end
    if fps_qid then
      fps_thread = love.thread.newThread("fpsthread.lua")
      fps_thread:start(fps_qid, DIR)
    end
  elseif not want and running and not fps_stop_sent then
    run("pkill -u \"$(id -u)\" -f '^luajit .*/fps\\.lua'")
    fps_stop_sent = true
    fps_chan:clear()
  end
  if S.page ~= 3 then return end
  local state
  if S.overlay.shown then
    state = "overlay"
  elseif not fps_qid then
    state = "noqueue"
  elseif now - fps_last < FRAME_TIMEOUT or S.play then
    -- While a game has the focus its page keeps a rate: a game below one frame in 2.5 s still has one, and "no
    -- frames" would flip in and out as single frames arrive.
    state = "live"
  else
    state = "idle"
  end
  if state ~= S.fps.state then
    S.fps.state = state
    if state ~= "live" then
      S.fps.ring, S.fps.fps, S.fps.shown, S.fps.wait = {}, nil, nil, nil
    end
    dirty = true
  end
  if state == "live" then
    -- After FRAME_TIMEOUT without a new frame the rate shown falls to one frame over the time since the last one, so a
    -- game that stopped drawing reads 0.
    local f = S.fps
    local since = now - fps_last
    local shown, wait = f.fps or 0, nil
    if #f.ring > 0 and since >= FRAME_TIMEOUT then
      shown, wait = math.min(shown, 1 / since), math.floor(since)
    end
    if math.floor(shown + 0.5) ~= math.floor((f.shown or -1) + 0.5) or wait ~= f.wait then dirty = true end
    f.shown, f.wait = shown, wait
  end
end

-- pads.lua runs only while the Trackpads page is shown. It reads the bottom touchscreen next to gamescope, so the
-- touches still reach this app, which only draws them.
local function pads_poll()
  local line = pads_chan:pop()
  while line do
    local p = S.pads
    if line == "ready" then
      p.state = "ready"
    elseif line == "exit" then
      if p.state == "starting" then
        p.state, p.err = "error", "The trackpad helper did not start."
      elseif p.state ~= "error" then
        p.state = "off"
      end
      p.L, p.R = false, false
    elseif line:find("^error ") then
      p.state, p.err = "error", line:sub(7)
    else
      local side, on = line:match("^([LR]) ([01])$")
      if side then p[side] = on == "1" end
    end
    dirty = true
    line = pads_chan:pop()
  end
end

-- The touch panel of the screen this app is on, from the list duodeck-session picked the screen from.
local function touch_node()
  local output = os.getenv("DUODECK_SECOND_OUTPUT")
  local f = output and io.open("/etc/duodeck/touch-panels")
  if not f then return nil end
  local node
  for line in f:lines() do
    local o, path = line:match("^(%S+)%s+(%S+)")
    if o == output then node = "/dev/input/by-path/" .. path .. "-event" end
  end
  f:close()
  return node
end

local function pads_manage()
  local want = S.page == TRACKPADS
  local running = pads_thread and pads_thread:isRunning()
  if want and not running and S.pads.state == "off" then
    local node = touch_node()
    if not node then
      S.pads = {state = "error", err = "No touchscreen is known for this screen."}
      dirty = true
      return
    end
    pads_stop_sent = false
    S.pads = {state = "starting"}
    pads_thread = love.thread.newThread(LINES_THREAD)
    pads_thread:start("exec luajit " .. sys.quote(DIR .. "/pads.lua") .. " " .. sys.quote(node), "pads_out")
  elseif not want and running and not pads_stop_sent then
    run("pkill -u \"$(id -u)\" -f '^luajit .*/pads\\.lua'")
    pads_stop_sent = true
  elseif not want and not running and S.pads.state == "error" then
    S.pads = {state = "off"}
  end
end

local finish_drag

local function set_page(i)
  if i == S.page then return end
  if S.drag then finish_drag() end
  if S.page == DUODECK then dd.leave() end
  S.page = i
  S.touches = {}
  dirty = true
  local now = love.timer.getTime()
  clock_tick()
  if i == 1 or i == 5 then
    due.slow, due.vol = 0, 0
  elseif i == DUODECK then
    dd.enter(now)
  elseif i == 3 then
    cpu_prev, due.fast = nil, 0
    refresh_overlay()
    qid_try = -1e9
  elseif i == 4 then
    due.dl = 0
  end
  due.clock = now + 1
end

local function step_brightness(dir)
  local b = sys.brightness(scan)
  if not b then return toast("No backlight found") end
  local v = bright_clamp(b.cur + dir * math.max(1, math.floor(b.max / 20 + 0.5)), b.max)
  if v == b.cur then return sfx("failed") end
  if not sys.set_brightness(scan, v) then return toast("Brightness is read-only") end
  put("bright", {cur = v, max = b.max})
  sfx(dir > 0 and "slider_up" or "slider_down")
end

local function step_volume(dir)
  if not S.volume then return end
  local pct = math.max(0, math.min(100, S.volume.pct + dir * 5))
  if pct == S.volume.pct then return sfx("failed") end
  vol_set(pct, true, "volume")
end

local function act(id)
  if id == "bright_minus" or id == "bright_plus" then
    step_brightness(id == "bright_plus" and 1 or -1)
  elseif id == "vol_minus" or id == "vol_plus" then
    step_volume(id == "vol_plus" and 1 or -1)
  elseif id == "mute" then
    run("timeout 3 pactl set-sink-mute @DEFAULT_SINK@ toggle; " .. VOL_GET, function(out)
      refresh_volume(out)
      -- Muting makes the sound inaudible, so as in Steam only the switch back on is heard.
      if S.volume and not S.volume.muted then sfx("toggle_off") end
    end, "audio")
  elseif id == "shot" then
    sfx("activate")
    toast("Taking screenshot")
    run("timeout 15 bash " .. sys.quote(DIR .. "/shot.sh"), function(out)
      local name = out:match("(duodeck[%w%-]+%.png)")
      toast(name and ("Saved " .. name) or "Screenshot failed")
    end)
  elseif id == "overlay" then
    if not S.overlay.available then return toast("Overlay is not running") end
    if not sys.toggle_overlay() then return toast("Overlay setting not writable") end
    refresh_overlay()
    sfx(S.overlay.shown and "toggle_on" or "toggle_off")
  end
end

-- A slider follows the finger that touched it, wherever that finger moves, until it lifts.
local function drag_to(x)
  local d = S.drag
  local f = pages.slider_frac(d.s, x)
  if d.s.id == "bright" then
    if not S.bright then return end
    local v = bright_clamp(f * S.bright.max, S.bright.max)
    if v ~= S.bright.cur then
      bright.want = v
      put("bright", {cur = v, max = S.bright.max})
    end
  elseif S.volume then
    vol_set(math.floor(f * 100 + 0.5), false)
  end
end

local function start_drag(touch, s, x)
  local start = s.id == "bright" and (S.bright and S.bright.cur) or (S.volume and S.volume.pct)
  if not start then return end
  S.drag = {touch = touch, s = s, start = start}
  drag_to(x)
end

finish_drag = function()
  local d = S.drag
  S.drag = nil
  if d.s.id == "bright" then
    bright_pump(love.timer.getTime(), true)
    local v = S.bright and S.bright.cur
    if v and v ~= d.start then sfx(v > d.start and "slider_up" or "slider_down") end
  elseif S.volume then
    vol_set(S.volume.pct, true, S.volume.pct ~= d.start and "volume" or nil)
  end
end

dd.init({
  S = S, run = run, busy = busy, toast = toast, sfx = sfx, now = love.timer.getTime,
  dirty = function() dirty = true end,
})

local function tick(now)
  if now >= due.clock then
    due.clock = now + 1
    clock_tick()
    if S.page == 5 then read_brightness() end
    if S.page == 3 or S.page == 5 then refresh_overlay() end
  end
  if now >= due.slow then
    due.slow = now + 5
    slow_sample(now)
  end
  if S.page == 3 and now >= due.fast then
    due.fast = now + 0.5
    fast_sample()
  end
  events_manage(now)
  if not events_thread and S.page == 5 and now >= due.vol then
    due.vol = now + 10
    refresh_volume()
  end
  if S.page == 4 and now >= due.dl then
    due.dl = now + 3
    scan_downloads(now)
  end
  watch_poll()
  reap()
  bright_pump(now, false)
  vol_pump(now)
  sound.update(now)
  fps_poll(now)
  fps_manage(now)
  pads_poll()
  pads_manage()
  dd.tick(now)
  if S.toast and now > S.toast.due then
    S.toast = nil
    dirty = true
  end
  if held and now >= held.next then
    held.next = now + 0.15
    act(held.id)
  end
end

local function button(id)
  for _, b in ipairs(pages.controls) do
    if b.id == id then return b end
  end
end

-- Each touch is followed by its id, so a finger on a trackpad or a second finger never moves a slider or releases a
-- button that another finger holds.
local function press(touch, x, y)
  if y >= 416 then
    for i, r in ipairs(pages.tab_rects) do
      if ui.inside(r, x, y) and i ~= S.page then
        set_page(i)
        sfx("tab")
      end
    end
    return
  end
  if S.page == DUODECK then return dd.press(touch, x, y) end
  if S.page ~= 5 then return end
  for _, s in ipairs(pages.sliders) do
    if ui.inside(s.hit, x, y) then
      if not S.drag then start_drag(touch, s, x) end
      return
    end
  end
  if S.pressed then return end
  for _, b in ipairs(pages.controls) do
    if ui.inside(b, x, y) then
      S.pressed, S.pressed_by = b.id, touch
      dirty = true
      if b.repeat_ then
        act(b.id)
        held = {id = b.id, next = love.timer.getTime() + 0.45}
      end
      return
    end
  end
end

local function unpress()
  held = nil
  S.pressed, S.pressed_by = nil, nil
  dirty = true
end

local function move(touch, x, y)
  if S.page == DUODECK then return dd.move(touch, x, y) end
  if S.drag and S.drag.touch == touch then drag_to(x) end
  if S.pressed and S.pressed_by == touch and not ui.inside(button(S.pressed), x, y) then unpress() end
end

local function release(touch)
  if S.page == DUODECK then return dd.release(touch) end
  if S.drag and S.drag.touch == touch then finish_drag() end
  if S.pressed and S.pressed_by == touch then
    local b = button(S.pressed)
    unpress()
    if not b.repeat_ then act(b.id) end
  end
end

-- Touches are handled as touches, not as the mouse SDL makes of the first finger, so the tabs answer a second
-- finger while another one is on a trackpad.
function love.mousepressed(x, y, button_, istouch)
  if button_ == 1 and not istouch then press("mouse", x, y) end
end

function love.mousemoved(x, y, _, _, istouch)
  if not istouch then move("mouse", x, y) end
end

function love.mousereleased(x, y, button_, istouch)
  if not istouch then release("mouse") end
end

function love.touchpressed(id, x, y)
  press(id, x, y)
  if S.page == TRACKPADS then
    S.touches[id] = {x = x, y = y}
    dirty = true
  end
end

function love.touchmoved(id, x, y)
  move(id, x, y)
  local t = S.touches[id]
  if t then
    t.x, t.y = x, y
    dirty = true
  end
end

function love.touchreleased(id)
  release(id)
  if S.touches[id] then
    S.touches[id] = nil
    dirty = true
  end
end

function love.keypressed(key)
  local n = #pages.tabs
  if key == "escape" then love.event.quit() end
  if S.page == DUODECK and dd.key(key, love.timer.getTime()) then return end
  if key == "left" then set_page((S.page - 2) % n + 1) end
  if key == "right" then set_page(S.page % n + 1) end
end

function love.visible() dirty = true end
function love.focus() dirty = true end

function love.errorhandler(msg)
  io.stderr:write("duodeck-bottom-screen: ", tostring(msg), "\n", debug.traceback(), "\n")
  return function() return 1 end
end

local drawn_at = -1e9

local function draw()
  lg.origin()
  lg.clear(ui.color.bg[1], ui.color.bg[2], ui.color.bg[3], 1)
  pages.draw(S)
  if LIVE_DIR then
    local name = LIVE_DIR .. "/page" .. S.page .. ".png"
    lg.captureScreenshot(function(img)
      local f = io.open(name, "wb")
      if f then
        f:write(img:encode("png"):getString())
        f:close()
      end
    end)
  end
  lg.present()
  dirty = false
end

local function shot_run()
  local fake = require("fake")
  local n = 0
  return function()
    love.event.pump()
    for name in love.event.poll() do
      if name == "quit" then return 0 end
    end
    if n >= #fake.names then return 0 end
    n = n + 1
    local name = fake.names[n]
    fake.apply(S, name)
    lg.origin()
    lg.clear(ui.color.bg[1], ui.color.bg[2], ui.color.bg[3], 1)
    pages.draw(S)
    lg.captureScreenshot(function(img)
      local f = assert(io.open(SHOT_DIR .. "/" .. name .. ".png", "wb"))
      f:write(img:encode("png"):getString())
      f:close()
    end)
    lg.present()
    love.timer.sleep(0.2)
  end
end

local function start_threads()
  local w = love.thread.newThread("watch.lua")
  w:start()
end

function love.run()
  if SHOT_DIR then return shot_run() end
  start_threads()
  due.clock = 0
  return function()
    love.event.pump()
    for name, a, b, c, d, e in love.event.poll() do
      if name == "quit" and not (love.quit and love.quit()) then return a or 0 end
      love.handlers[name](a, b, c, d, e)
    end
    local now = love.timer.getTime()
    tick(now)
    local frame = (S.page == TRACKPADS and S.play) and PADS_GAME_FRAME or FRAME
    if dirty and lg.isActive() and now - drawn_at >= frame - 0.002 then
      draw()
      drawn_at = now
    end
    local wait = IDLE_WAIT
    if dirty or held or S.drag or dd.animating() or (S.page == TRACKPADS and next(S.touches) ~= nil) then
      local slot = drawn_at + frame - love.timer.getTime()
      wait = slot > 0.001 and slot or frame
    end
    love.timer.sleep(wait)
  end
end
