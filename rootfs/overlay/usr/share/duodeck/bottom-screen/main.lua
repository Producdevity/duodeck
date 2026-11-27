-- SPDX-License-Identifier: GPL-3.0-or-later
-- DuoDeck bottom-screen companion. Draws only when something on the shown page changed and sleeps between polls.
-- DUODECK_BOTTOM_SHOT=<dir> instead renders every page with invented data into <dir> and quits.
-- DUODECK_BOTTOM_LIVE=<dir> runs normally and also saves each drawn frame of the live data as <dir>/page<N>.png.
local ffi = require("ffi")
local ui = require("ui")
local sys = require("sys")
local pages = require("pages")

ffi.cdef([[
int ftok(const char *path, int id);
int msgget(int key, int flags);
]])

local lg = love.graphics
local SHOT_DIR = os.getenv("DUODECK_BOTTOM_SHOT")
local LIVE_DIR = os.getenv("DUODECK_BOTTOM_LIVE")
local IDLE_SLEEP, BUSY_SLEEP = 0.05, 0.033
local DIR = love.filesystem.getSource()

local S = {
  page = 1, clock = "", date = "", now_wall = os.time(), cpu = {}, temps = {}, downloads = {},
  overlay = {available = false}, fps = {state = "idle", ring = {}}, pads = {state = "off"}, touches = {},
}
local dirty = true
local scan = sys.scan()
local root = sys.steam_root()
local due = {clock = 0, slow = 0, fast = 0, vol = 0, dl = 0}
local held, cpu_prev, ssid, ssid_at, dl_prev = nil, nil, nil, -1e9, {}
local run_req, run_res = love.thread.getChannel("run_req"), love.thread.getChannel("run_res")
local runner, jobs, pending, next_id = nil, {}, 0, 0
local watch_chan = love.thread.getChannel("root_props")
local fps_chan = love.thread.getChannel("fps_out")
local fps_thread, fps_qid, fps_stop_sent, fps_last, qid_try = nil, nil, false, -1e9, -1e9
local TRACKPADS = 6
local pads_chan = love.thread.getChannel("pads_out")
local pads_thread, pads_stop_sent = nil, false
local PADS_THREAD = [[
require("love.thread")
local proc = require("proc")
local cmd, out = ..., love.thread.getChannel("pads_out")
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

local function run(cmd, fn)
  if not runner then
    runner = love.thread.newThread("runner.lua")
    runner:start()
  end
  next_id = next_id + 1
  jobs[next_id] = fn or true
  pending = pending + 1
  run_req:push({id = next_id, cmd = cmd})
end

local function reap()
  local r = run_res:pop()
  while r do
    local fn = jobs[r.id]
    jobs[r.id] = nil
    pending = pending - 1
    if type(fn) == "function" then fn(r.out) end
    r = run_res:pop()
  end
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
  end
  put("clock", clock_24h and os.date("%H:%M", t) or (os.date("%I:%M %p", t):gsub("^0", "")))
  put("date", os.date("%A, %d %B", t))
end

local function refresh_volume(out)
  if out then
    put("volume", sys.parse_volume(out))
  else
    run("timeout 3 wpctl get-volume @DEFAULT_AUDIO_SINK@", refresh_volume)
  end
end

local function refresh_overlay()
  put("overlay", sys.overlay())
end

local function slow_sample(now)
  put("battery", sys.battery(scan))
  put("bright", sys.brightness(scan))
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

local function summarize(ring)
  local n = #ring
  local from = math.max(1, n - 59)
  local sum, copy = 0, {}
  for i = from, n do
    sum = sum + ring[i]
    copy[#copy + 1] = ring[i]
  end
  table.sort(copy)
  local avg = sum / #copy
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
  elseif now - fps_last < 2.5 then
    state = "live"
  else
    state = "idle"
  end
  if state ~= S.fps.state then
    S.fps.state = state
    if state ~= "live" then
      S.fps.ring, S.fps.fps = {}, nil
    end
    dirty = true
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
    pads_thread = love.thread.newThread(PADS_THREAD)
    pads_thread:start("exec luajit " .. sys.quote(DIR .. "/pads.lua") .. " " .. sys.quote(node))
  elseif not want and running and not pads_stop_sent then
    run("pkill -u \"$(id -u)\" -f '^luajit .*/pads\\.lua'")
    pads_stop_sent = true
  elseif not want and not running and S.pads.state == "error" then
    S.pads = {state = "off"}
  end
end

local function set_page(i)
  if i == S.page then return end
  S.page = i
  S.touches = {}
  dirty = true
  local now = love.timer.getTime()
  clock_tick()
  if i == 1 or i == 5 then
    due.slow, due.vol = 0, 0
  elseif i == 3 then
    cpu_prev, due.fast = nil, 0
    refresh_overlay()
    qid_try = -1e9
  elseif i == 4 then
    due.dl = 0
  end
  due.clock = now + 1
end

local function act(id)
  if id == "bright_minus" or id == "bright_plus" then
    local b = sys.brightness(scan)
    if not b then return toast("No backlight found") end
    local step = math.max(1, math.floor(b.max / 20 + 0.5))
    local low = math.max(1, math.ceil(b.max * 0.05))
    local v = math.max(low, math.min(b.max, b.cur + (id == "bright_plus" and step or -step)))
    if sys.set_brightness(scan, v) then
      put("bright", {cur = v, max = b.max})
    else
      toast("Brightness is read-only")
    end
  elseif id == "vol_minus" or id == "vol_plus" then
    if pending > 1 then return end
    local delta = id == "vol_plus" and "5%+" or "5%-"
    run("timeout 3 wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ " .. delta .. " && timeout 3 wpctl get-volume @DEFAULT_AUDIO_SINK@", refresh_volume)
  elseif id == "mute" then
    run("timeout 3 wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle; timeout 3 wpctl get-volume @DEFAULT_AUDIO_SINK@", refresh_volume)
  elseif id == "shot" then
    toast("Taking screenshot")
    run("timeout 15 bash " .. sys.quote(DIR .. "/shot.sh"), function(out)
      local name = out:match("(duodeck[%w%-]+%.png)")
      toast(name and ("Saved " .. name) or "Screenshot failed")
    end)
  elseif id == "overlay" then
    if not S.overlay.available then return toast("Overlay is not running") end
    if not sys.toggle_overlay() then return toast("Overlay setting not writable") end
    refresh_overlay()
  end
end

local function tick(now)
  if now >= due.clock then
    due.clock = now + 1
    clock_tick()
  end
  if now >= due.slow then
    due.slow = now + 5
    slow_sample(now)
  end
  if S.page == 3 and now >= due.fast then
    due.fast = now + 0.5
    fast_sample()
  end
  if (S.page == 1 or S.page == 5) and now >= due.vol then
    due.vol = now + 10
    refresh_volume()
  end
  if S.page == 4 and now >= due.dl then
    due.dl = now + 3
    scan_downloads(now)
  end
  watch_poll()
  reap()
  fps_poll(now)
  fps_manage(now)
  pads_poll()
  pads_manage()
  if S.toast and now > S.toast.due then
    S.toast = nil
    dirty = true
  end
  if held and now >= held.next then
    held.next = now + 0.15
    act(held.id)
  end
end

local function press(x, y)
  if y >= 416 then
    for i, r in ipairs(pages.tab_rects) do
      if ui.inside(r, x, y) then set_page(i) end
    end
    return
  end
  if S.page ~= 5 then return end
  for _, b in ipairs(pages.controls) do
    if ui.inside(b, x, y) then
      S.pressed = b.id
      dirty = true
      act(b.id)
      if b.repeat_ then held = {id = b.id, next = love.timer.getTime() + 0.45} end
    end
  end
end

local function release()
  held = nil
  if S.pressed then
    S.pressed = nil
    dirty = true
  end
end

-- Touches are handled as touches, not as the mouse SDL makes of the first finger, so the tabs answer a second
-- finger while another one is on a trackpad.
function love.mousepressed(x, y, button, istouch)
  if button == 1 and not istouch then press(x, y) end
end

function love.mousereleased(x, y, button, istouch)
  if not istouch then release() end
end

function love.touchpressed(id, x, y)
  press(x, y)
  if S.page == TRACKPADS then
    S.touches[id] = {x = x, y = y}
    dirty = true
  end
end

function love.touchmoved(id, x, y)
  local t = S.touches[id]
  if t then
    t.x, t.y = x, y
    dirty = true
  end
end

function love.touchreleased(id)
  release()
  if S.touches[id] then
    S.touches[id] = nil
    dirty = true
  end
end

function love.keypressed(key)
  local n = #pages.tabs
  if key == "escape" then love.event.quit() end
  if key == "left" then set_page((S.page - 2) % n + 1) end
  if key == "right" then set_page(S.page % n + 1) end
end

function love.visible() dirty = true end
function love.focus() dirty = true end

function love.errorhandler(msg)
  io.stderr:write("duodeck-bottom-screen: ", tostring(msg), "\n", debug.traceback(), "\n")
  return function() return 1 end
end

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
    tick(love.timer.getTime())
    if dirty and lg.isActive() then draw() end
    love.timer.sleep(held and BUSY_SLEEP or IDLE_SLEEP)
  end
end
