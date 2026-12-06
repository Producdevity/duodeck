-- SPDX-License-Identifier: GPL-3.0-or-later
-- DuoDeck bottom-screen companion.
-- DUODECK_BOTTOM_SHOT=<dir>: render every page with invented data into <dir> and quit.
-- DUODECK_BOTTOM_LIVE=<dir>: run normally and save each drawn frame as <dir>/page<N>.png.
local ui = require("ui")
local sys = require("sys")
local pages = require("pages")
local sound = require("sound")
local dd = require("dd")
local power = require("power")
local frames = require("frames")
local gpuload = require("gpuload")
local settings = require("settings")
local sticks = require("sticks")
local json = require("json")

local lg = love.graphics
local SHOT_DIR = os.getenv("DUODECK_BOTTOM_SHOT")
local LIVE_DIR = os.getenv("DUODECK_BOTTOM_LIVE")
-- Sleeping IDLE_WAIT (FRAME while a finger is down) instead of waiting in SDL for events: waiting cost more CPU, idle and
-- while drawing, for no lower latency.
local IDLE_WAIT, FRAME = 0.05, 1 / 60
-- At 60 Hz the Trackpads page took about 7 % of Balatro's frame rate, so it draws at half that while a game has the focus.
local PADS_GAME_FRAME = 1 / 30
-- Each backlight write runs a udev rule (70-duodeck-backlight.rules) and each volume change starts pactl.
local BRIGHT_GAP, VOL_GAP = 0.05, 0.2
local DIR = love.filesystem.getSource()

local HOME, PERF, CONTROLS, TRACKPADS, DUODECK = pages.HOME, pages.PERF, pages.CONTROLS, pages.TRACKPADS, pages.DUODECK
local DL_GAP, DL_FULL_GAP = 3, 60

local S = {
  page = HOME, clock = "", date = "", now_wall = os.time(), cpu = {}, temps = {}, downloads = {},
  overlay = {available = false}, fps = {ring = {}}, pads = {state = "off"}, touches = {}, bright = {},
  separate = sys.separate_brightness(),
}
local dirty = true
local scan = sys.scan()
local root = sys.steam_root()
local due = {clock = 0, slow = 0, fast = 0, vol = 0, dl = 0, dl_full = 0, events = 0}
local cpu_prev, ssid, ssid_at, dl_prev = nil, nil, -1e9, {}
local lanes, jobs, next_id = {}, {}, 0
local ui_sounds = true
local watch_chan = love.thread.getChannel("root_props")
local backlight_chan = love.thread.getChannel("backlight")
local pads_chan = love.thread.getChannel("pads_out")
local pads_thread, pads_stop_sent = nil, false
local events_chan = love.thread.getChannel("audio_events")
local events_thread, events_tried = nil, -1e9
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

-- `pactl subscribe` gets SIGTERM however this process ends, or it would outlive the app.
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

-- Steam's own lowest level: 1 %, level 16 of 1600.
local BRIGHT_MIN = 0.01
local bright = {want = {}, at = {}}

local function bright_clamp(v, max)
  return math.max(math.max(1, math.ceil(max * BRIGHT_MIN)), math.min(max, math.floor(v + 0.5)))
end

local function bright_pump(now, final)
  for screen, v in pairs(bright.want) do
    if final or now - (bright.at[screen] or -1e9) >= BRIGHT_GAP then
      bright.want[screen], bright.at[screen] = nil, now
      if not sys.set_brightness(scan, screen, v) then toast("Brightness is read-only") end
    end
  end
end

local function dragging(screen)
  return S.drag and S.drag.s.id == "bright" and S.drag.s.screen == screen
end

local function read_brightness()
  for screen in pairs(sys.BACKLIGHTS) do
    S.bright[screen] = sys.brightness(scan, screen)
  end
  dirty = true
end

local function backlight_poll()
  local m = backlight_chan:pop()
  while m do
    local screen, value = m[1], m[2]
    local b = S.bright[screen]
    if b and b.cur ~= value and not bright.want[screen] and not dragging(screen) then
      b.cur = value
      if S.page == CONTROLS then dirty = true end
    end
    m = backlight_chan:pop()
  end
end

-- Back to linked, the bottom screen takes the top screen's level; from then on udev keeps them equal.
local function set_separate(on)
  if not sys.set_separate_brightness(on) then return toast("Cannot change this setting") end
  S.separate = on
  local top, bottom = S.bright.top, S.bright.bottom
  if not on and top and bottom then
    local v = bright_clamp(top.cur / top.max * bottom.max, bottom.max)
    if v ~= bottom.cur and sys.set_brightness(scan, "bottom", v) then bottom.cur = v end
  end
  sfx(on and "toggle_on" or "toggle_off")
  dirty = true
end

local function refresh_overlay()
  put("overlay", sys.overlay())
end

local function slow_sample(now)
  put("battery", sys.battery(scan))
  power.sample(now)
  refresh_overlay()
  local w = sys.wifi()
  if w and S.page == HOME and now - ssid_at > 60 then
    ssid_at = now
    run("timeout 3 nmcli -t -f ACTIVE,SSID dev wifi 2>/dev/null || timeout 3 iwctl station " .. sys.quote(w.iface) .. " show 2>/dev/null", function(out)
      ssid = sys.parse_ssid(out)
      if S.wifi then put("wifi", {iface = S.wifi.iface, dbm = S.wifi.dbm, ssid = ssid}) end
    end)
  end
  if not w then ssid, ssid_at = nil, -1e9 end
  put("wifi", w and {iface = w.iface, dbm = w.dbm, ssid = ssid})
end

local function fast_sample(now)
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
  put("gpu_load", gpuload.sample(now))
  put("mem", sys.mem())
  put("temps", sys.temps(scan))
end

local function emulator_name(id)
  for _, e in ipairs(S.dd.emu and S.dd.emu.list or {}) do
    if e.emulator == id then return e.name end
  end
  return id
end

local function scan_downloads(now, full)
  local known = {}
  for _, d in ipairs(S.downloads) do
    if d.id then known[d.id] = true end
  end
  local list = sys.downloads(root, full, known)
  for _, d in ipairs(list) do
    local p = dl_prev[d.id]
    if p and now > p.t and d.done >= p.done then d.rate = (d.done - p.done) / (now - p.t) end
    dl_prev[d.id] = {done = d.done, t = now}
  end
  table.sort(list, function(a, b) return a.state == "Downloading" and b.state ~= "Downloading" end)
  for _, j in ipairs(sys.emulator_jobs(json)) do
    list[#list + 1] = {name = emulator_name(j.emulator), done = j.done, total = j.total, state = settings.job_phase(j.phase)}
  end
  put("downloads", list)
end

-- Library art is up to 3840 px wide; the page shows at most 640 px, so keep a panel-sized copy.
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

local focus = {app = nil, focusable = {}}

local function stop_play()
  if not S.play then return end
  if S.play.art then S.play.art:release() end
  S.play = nil
  dirty = true
end

-- 0 is no app and 769 is Steam's own interface. A game stays the one playing while Steam's menus or the Quick Access
-- menu have the focus over it: it is still in the focusable list then.
local function focus_update()
  local id = focus.app
  if id == 0 or id == 769 then id = nil end
  if not id then
    if not (S.play and focus.focusable[S.play.appid]) then stop_play() end
    return
  end
  if S.play and S.play.appid == id then return end
  stop_play()
  local path = sys.find_art(root, id)
  S.play = {
    appid = id, name = sys.app_name(root, id) or (id >= 2 ^ 31 and "Non-Steam game" or ("App " .. id)),
    since = sys.game_started_at(id) or os.time(), art = path and load_art(path),
  }
  dirty = true
end

local function watch_poll()
  local line = watch_chan:pop()
  while line do
    if type(line) == "string" and line:find("^GAMESCOPE_FOCUSED_APP%(") then
      focus.app = sys.parse_cardinals(line)[1]
      focus_update()
    elseif type(line) == "string" and line:find("^GAMESCOPE_FOCUSABLE_APPS%(") then
      focus.focusable = {}
      for _, id in ipairs(sys.parse_cardinals(line)) do focus.focusable[id] = true end
      focus_update()
    end
    line = watch_chan:pop()
  end
end

local HISTORY, GRAPH = 600, 120
local fps = {hist = {}, app = nil, polled = -1e9, frame_at = nil}

local function percentile(sorted, q)
  return sorted[math.max(1, math.ceil(#sorted * q))]
end

local function fps_reset()
  fps.hist, fps.frame_at = {}, nil
  S.fps = {ring = {}}
  dirty = true
end

local function fps_summarize()
  local hist, f = fps.hist, S.fps
  local span, n = 0, 0
  for i = #hist, 1, -1 do
    span, n = span + hist[i], n + 1
    if span >= 1000 then break end
  end
  f.fps, f.avg = n * 1000 / span, span / n
  local ring = {}
  for i = math.max(1, #hist - GRAPH + 1), #hist do ring[#ring + 1] = hist[i] end
  f.ring = ring
  local sorted = {unpack(ring)}
  table.sort(sorted)
  f.p95 = percentile(sorted, 0.95)
  sorted = {unpack(hist)}
  table.sort(sorted)
  f.low = #sorted >= 100 and 1000 / percentile(sorted, 0.99) or nil
end

-- gap: seconds until the next poll. A frame older than that plus half a second means the game stopped drawing.
local function fps_update(now, gap)
  local appid = S.play and S.play.appid
  if appid ~= fps.app or now - fps.polled > 5 then
    fps.app = appid
    fps_reset()
  end
  fps.polled = now
  local f = S.fps
  if not appid then return end
  if not frames.available(now) then
    if f.state ~= "nodata" then
      f.state = "nodata"
      dirty = true
    end
    return
  end
  f.state = "live"
  local new = frames.poll(now, appid)
  if #new > 0 then
    local hist = fps.hist
    for _, ms in ipairs(new) do hist[#hist + 1] = ms end
    if #hist > HISTORY then fps.hist = {unpack(hist, #hist - HISTORY + 1)} end
    fps.frame_at = now
    fps_summarize()
    dirty = true
  end
  if not fps.frame_at then return end
  local since = now - fps.frame_at
  local shown, wait = f.fps, nil
  if since > gap + 0.5 then shown, wait = math.min(f.fps, 1 / since), math.floor(since) end
  if math.floor(shown + 0.5) ~= math.floor((f.shown or -1) + 0.5) or wait ~= f.wait then dirty = true end
  f.shown, f.wait = shown, wait
end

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

local cal_close

local function set_page(i)
  if i == S.page then return end
  if S.drag then finish_drag() end
  if S.page == DUODECK then dd.leave() end
  if S.page == CONTROLS and S.cal and S.cal.phase == "test" then cal_close() end
  S.page = i
  S.touches = {}
  dirty = true
  local now = love.timer.getTime()
  clock_tick()
  if i == HOME or i == PERF then
    cpu_prev, due.fast, due.slow = nil, 0, 0
    gpuload.reset()
  end
  if i == HOME then
    due.dl = 0
  elseif i == CONTROLS then
    due.vol = 0
    read_brightness()
  elseif i == DUODECK then
    dd.enter(now)
  elseif i == PERF then
    refresh_overlay()
  end
  due.clock = now + 1
end

local CAL_STATUS = "/run/duodeck-stick-calibrate.json"
local CAL_FILE = "/etc/inputplumber/calibration/adc-joystick"
local CAL_DEADLINE = 30

-- The test view: both sticks as InputPlumber reports them, drawn live against their edge until the user leaves.
local function cal_test(message, detail)
  sticks.reset()
  S.cal = {phase = "test", message = message, detail = detail}
  dirty = true
end

cal_close = function()
  sticks.reset()
  S.cal = nil
  dirty = true
end

local function cal_open()
  local f = io.open(CAL_FILE)
  if f then f:close() end
  cal_test(f and "Sticks calibrated" or "Sticks not calibrated")
end

local function cal_view_live()
  return S.page == CONTROLS and S.cal ~= nil and S.cal.phase == "test"
end

-- Steam and the game get no input from the gamepad while the test view is open or a calibration runs.
local function cal_holds_input()
  return S.cal ~= nil and (S.cal.phase ~= "test" or S.page == CONTROLS)
end

local function cal_sticks(now)
  sticks.hold(cal_holds_input(), now)
  if sticks.poll(now) and cal_view_live() then
    S.cal.sticks = sticks.state()
    dirty = true
  end
  put("hold_failure", S.cal and sticks.failure(now) or nil)
end

local function cal_read(now)
  local cal = S.cal
  local f = io.open(CAL_STATUS)
  local state = f and json.decode(f:read("*a"))
  if f then f:close() end
  -- A file from an earlier run stays until the new run replaces it.
  if type(state) == "table" and (state.started or 0) >= cal.since - 1 then
    state.since, state.due = cal.since, cal.due
    put("cal", state)
  elseif now > cal.due then
    put("cal", {phase = "failed", message = "Calibration did not start", since = cal.since, due = cal.due})
  end
  if S.cal.phase ~= "done" and S.cal.phase ~= "failed" and now > S.cal.due then
    put("cal", {phase = "failed", message = "Calibration did not finish", since = cal.since, due = cal.due})
  end
end

local function cal_poll(now)
  local cal = S.cal
  if not cal or cal.phase == "test" then return end
  if cal.phase ~= "done" and cal.phase ~= "failed" then cal_read(now) end
  if S.cal.phase == "done" then
    sfx("toggle_on")
    cal_test("Sticks calibrated")
  elseif S.cal.phase == "failed" then
    sfx("failed")
    cal_test("Calibration failed", S.cal.detail or S.cal.message)
  end
end

local function act(id)
  local profile = id:match("^profile:(.+)$")
  if profile then
    power.choose(profile, love.timer.getTime())
  elseif id == "tiles" then
    set_page(PERF)
    sfx("tab")
  elseif id == "separate" then
    set_separate(not S.separate)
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
  elseif id == "calibrate" then
    sfx("activate")
    cal_open()
  elseif id == "cal_done" then
    sfx("activate")
    cal_close()
  elseif id == "cal_start" then
    sfx("activate")
    sticks.reset()
    put("cal", {phase = "starting", message = "Starting", since = os.time(), due = love.timer.getTime() + CAL_DEADLINE})
    run("timeout 5 systemctl start --no-block duodeck-stick-calibrate.service 2>&1 && echo started", function(out)
      if not out:find("started") and S.cal and S.cal.phase == "starting" then
        put("cal", {phase = "failed", message = "Calibration could not start", since = S.cal.since, due = S.cal.due})
        sfx("failed")
      end
    end)
  elseif id == "overlay" then
    if not S.overlay.available then return toast("Overlay is not running") end
    if not sys.toggle_overlay() then return toast("Overlay setting not writable") end
    refresh_overlay()
    sfx(S.overlay.shown and "toggle_on" or "toggle_off")
  end
end

local function drag_to(x)
  local d = S.drag
  local f = pages.slider_frac(d.s, x)
  if d.s.id == "bright" then
    local b = S.bright[d.s.screen]
    if not b then return end
    local v = bright_clamp(f * b.max, b.max)
    if v ~= b.cur then
      bright.want[d.s.screen], b.cur = v, v
      dirty = true
    end
  elseif S.volume then
    vol_set(math.floor(f * 100 + 0.5), false)
  end
end

local function start_drag(touch, s, x)
  local start
  if s.id == "bright" then
    start = S.bright[s.screen] and S.bright[s.screen].cur
  else
    start = S.volume and S.volume.pct
  end
  if not start then return end
  S.drag = {touch = touch, s = s, start = start}
  drag_to(x)
end

finish_drag = function()
  local d = S.drag
  S.drag = nil
  if d.s.id == "bright" then
    bright_pump(love.timer.getTime(), true)
    local v = S.bright[d.s.screen] and S.bright[d.s.screen].cur
    if v and v ~= d.start then sfx(v > d.start and "slider_up" or "slider_down") end
  elseif S.volume then
    vol_set(S.volume.pct, true, S.volume.pct ~= d.start and "volume" or nil)
  end
end

local api = {
  S = S, run = run, busy = busy, toast = toast, sfx = sfx, now = love.timer.getTime, page = DUODECK,
  dirty = function() dirty = true end,
}
dd.init(api)
power.init(api)
read_brightness()

local function tick(now)
  local playing_home = S.page == HOME and S.play
  if now >= due.clock then
    due.clock = now + 1
    clock_tick()
    if S.page == PERF then refresh_overlay() end
  end
  if now >= due.slow then
    due.slow = now + 5
    slow_sample(now)
  end
  -- One timer for every live reading: each change redraws the page, and a redraw costs far more than the reads.
  if (S.page == PERF or playing_home) and now >= due.fast then
    local gap = S.page == PERF and 0.5 or 1
    due.fast = now + gap
    fast_sample(now)
    fps_update(now, gap)
  end
  events_manage(now)
  if not events_thread and S.page == CONTROLS and now >= due.vol then
    due.vol = now + 10
    refresh_volume()
  end
  if S.page == HOME and now >= due.dl then
    due.dl = now + DL_GAP
    local full = now >= due.dl_full
    if full then due.dl_full = now + DL_FULL_GAP end
    scan_downloads(now, full)
  end
  watch_poll()
  backlight_poll()
  cal_poll(now)
  cal_sticks(now)
  reap()
  bright_pump(now, false)
  vol_pump(now)
  sound.update(now)
  power.tick(now, S.page == PERF)
  pads_poll()
  pads_manage()
  dd.tick(now)
  if S.toast and now > S.toast.due then
    S.toast = nil
    dirty = true
  end
end

local function targets()
  if S.page == CONTROLS and S.cal then
    return S.cal.phase == "test" and pages.cal_buttons() or {}, {}
  elseif S.page == CONTROLS then
    local L = pages.controls_layout(S)
    local t = {L.separate, L.mute}
    for _, b in ipairs(L.buttons) do t[#t + 1] = b end
    return t, L.sliders
  elseif S.page == PERF then
    return pages.perf_targets(S), {}
  elseif S.page == HOME and S.play then
    return {{id = "tiles", x = 16, y = pages.tiles.y, w = 608, h = pages.tiles.h}}, {}
  end
  return {}, {}
end

local function target(id)
  for _, t in ipairs((targets())) do
    if t.id == id then return t end
  end
end

-- Each touch carries its id, so one finger never moves a slider or releases a button that another holds.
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
  local buttons, sliders = targets()
  for _, s in ipairs(sliders) do
    if ui.inside(s.hit, x, y) then
      if not S.drag then start_drag(touch, s, x) end
      return
    end
  end
  if S.pressed then return end
  for _, b in ipairs(buttons) do
    if ui.inside(b, x, y) then
      S.pressed, S.pressed_by = b.id, touch
      dirty = true
      return
    end
  end
end

local function unpress()
  S.pressed, S.pressed_by = nil, nil
  dirty = true
end

local function move(touch, x, y)
  if S.page == DUODECK then return dd.move(touch, x, y) end
  if S.drag and S.drag.touch == touch then drag_to(x) end
  if S.pressed and S.pressed_by == touch then
    local b = target(S.pressed)
    if not (b and ui.inside(b, x, y)) then unpress() end
  end
end

local function release(touch)
  if S.page == DUODECK then return dd.release(touch) end
  if S.drag and S.drag.touch == touch then finish_drag() end
  if S.pressed and S.pressed_by == touch then
    local id = S.pressed
    unpress()
    act(id)
  end
end

-- Touches, not the mouse SDL makes of the first finger, so the tabs answer a second finger while one is on a trackpad.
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
  if S.page == DUODECK and dd.keyboard_open() then return dd.key(key, love.timer.getTime()) end
  if key == "escape" then love.event.quit() end
  if S.page == DUODECK and dd.key(key, love.timer.getTime()) then return end
  if key == "left" then set_page((S.page - 2) % n + 1) end
  if key == "right" then set_page(S.page % n + 1) end
end

function love.textinput(text)
  if S.page == DUODECK then dd.textinput(text) end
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
  love.thread.newThread("watch.lua"):start()
  if next(scan.backlight) then love.thread.newThread("blwatch.lua"):start(scan.backlight) end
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
    if dirty or S.drag or dd.animating() or cal_view_live() or (S.page == TRACKPADS and next(S.touches) ~= nil) then
      local slot = drawn_at + frame - love.timer.getTime()
      wait = slot > 0.001 and slot or frame
    end
    love.timer.sleep(wait)
  end
end
