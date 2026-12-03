-- SPDX-License-Identifier: GPL-3.0-or-later
local ui = require("ui")
local geom = require("padgeom")
local settings = require("settings")
local lg = love.graphics
local c = ui.color

local M = {}

M.tabs = {"STATUS", "PLAYING", "PERF", "DOWNLOADS", "CONTROLS", "TRACKPADS", "DUODECK"}
M.tab_rects = {}
for i = 1, #M.tabs do
  local x = math.floor((i - 1) * 640 / #M.tabs)
  M.tab_rects[i] = {x = x, y = 416, w = math.floor(i * 640 / #M.tabs) - x, h = 64}
end

M.controls = {
  {id = "bright_minus", label = "-", x = 28, y = 58, w = 72, h = 48, repeat_ = true},
  {id = "bright_plus", label = "+", x = 540, y = 58, w = 72, h = 48, repeat_ = true},
  {id = "vol_minus", label = "-", x = 28, y = 170, w = 72, h = 48, repeat_ = true},
  {id = "vol_plus", label = "+", x = 540, y = 170, w = 72, h = 48, repeat_ = true},
  {id = "mute", x = 16, y = 236, w = 296, h = 68, toggle = true},
  {id = "overlay", x = 328, y = 236, w = 296, h = 68, toggle = true},
}

M.calibrate_tool = "/usr/local/bin/duodeck-stick-calibrate"
local tool = io.open(M.calibrate_tool)
M.can_calibrate = tool ~= nil
if tool then tool:close() end
if M.can_calibrate then
  table.insert(M.controls, {id = "shot", x = 16, y = 316, w = 296, h = 60})
  table.insert(M.controls, {id = "calibrate", x = 328, y = 316, w = 296, h = 60})
else
  table.insert(M.controls, {id = "shot", x = 16, y = 316, w = 608, h = 60})
end

M.sliders = {
  {id = "bright", x = 116, y = 82, w = 408, hit = {x = 104, y = 40, w = 432, h = 76}},
  {id = "vol", x = 116, y = 194, w = 408, hit = {x = 104, y = 152, w = 432, h = 76}},
}

function M.slider_frac(s, x)
  return math.max(0, math.min(1, (x - s.x - 12) / (s.w - 24)))
end

local function label(text, x, y)
  ui.label(text, x, y)
end

local icons = {
  function(x, y, col)
    lg.circle("line", x, y, 10)
    lg.line(x, y - 6, x, y, x + 5, y + 3)
  end,
  function(x, y, col)
    lg.polygon("fill", x - 6, y - 9, x - 6, y + 9, x + 9, y)
  end,
  function(x, y, col)
    lg.rectangle("fill", x - 9, y + 1, 5, 9, 1, 1)
    lg.rectangle("fill", x - 2, y - 5, 5, 15, 1, 1)
    lg.rectangle("fill", x + 5, y - 10, 5, 20, 1, 1)
  end,
  function(x, y, col)
    lg.line(x, y - 10, x, y + 3)
    lg.polygon("fill", x - 7, y, x + 7, y, x, y + 8)
    lg.line(x - 9, y + 11, x + 9, y + 11)
  end,
  function(x, y, col)
    lg.line(x - 10, y - 5, x + 10, y - 5)
    lg.line(x - 10, y + 5, x + 10, y + 5)
    lg.circle("fill", x + 3, y - 5, 4)
    lg.circle("fill", x - 4, y + 5, 4)
  end,
  function(x, y, col)
    lg.rectangle("line", x - 12, y - 7, 10, 14, 2, 2)
    lg.rectangle("line", x + 2, y - 7, 10, 14, 2, 2)
  end,
  function(x, y, col)
    lg.rectangle("line", x - 8, y - 11, 16, 9, 2, 2)
    lg.rectangle("line", x - 8, y + 2, 16, 9, 2, 2)
    lg.circle("fill", x, y + 6.5, 1.5)
  end,
}

local function tab_bar(S)
  ui.set(c.bg)
  lg.rectangle("fill", 0, 416, 640, 64)
  lg.setLineWidth(1)
  for i, name in ipairs(M.tabs) do
    local r = M.tab_rects[i]
    local on = i == S.page
    if on then
      ui.set(c.card)
      lg.rectangle("fill", r.x, r.y + 1, r.w, r.h - 1)
    end
    local col = on and c.text or c.dim
    ui.set(col)
    lg.setLineWidth(2)
    icons[i](r.x + r.w / 2, r.y + 23, col)
    lg.setLineWidth(1)
    ui.label(name, r.x, r.y + 42, col, "center", r.w, 0)
  end
  ui.set(c.line)
  lg.rectangle("fill", 0, 416, 640, 1)
end

local function signal_bars(x, y, w, h, dbm)
  local lit = 0
  if dbm then lit = dbm >= -55 and 4 or dbm >= -65 and 3 or dbm >= -75 and 2 or dbm >= -85 and 1 or 0 end
  local bw = math.floor(w / 4 - 2)
  for i = 1, 4 do
    local bh = math.floor(h * (0.3 + 0.7 * (i - 1) / 3) + 0.5)
    ui.shape(x + (i - 1) * (bw + 3), y + h - bh, bw, bh, 1, i <= lit and c.text or c.track)
  end
end

local fade
local function fade_image()
  if not fade then
    local d = love.image.newImageData(1, 64)
    d:mapPixel(function(_, y)
      local t = y / 63
      return c.bg[1], c.bg[2], c.bg[3], t * t
    end)
    fade = lg.newImage(d)
    fade:setFilter("linear", "linear")
  end
  return fade
end

local function power_graph(x, y, w, h, hist, color)
  ui.shape(x, y, w, h, 2, c.bg)
  local n = #hist
  local top = 8
  for _, v in ipairs(hist) do top = math.max(top, math.ceil(v / 4) * 4) end
  if n >= 2 then
    local pts = {}
    for i, v in ipairs(hist) do
      pts[#pts + 1] = x + w * (i - 1) / (n - 1)
      pts[#pts + 1] = y + h - 2 - (h - 4) * math.min(v, top) / top
    end
    ui.set(color)
    lg.setLineWidth(2)
    lg.line(pts)
    lg.setLineWidth(1)
  end
end

local function status(S)
  ui.card(16, 16, 608, 252)
  ui.clock(S.clock, 0, 44, 128, c.text, 640)
  ui.text(S.date, 0, 196, 28, c.dim, "center", 640)

  ui.card(16, 280, 200, 124)
  label("WI-FI", 32, 294)
  if S.wifi then
    local font = ui.font(20, true)
    ui.text(ui.fit(font, S.wifi.ssid or "Connected", 168), 32, 346, 20, c.text, nil, nil, true)
    ui.text(S.wifi.dbm and (S.wifi.dbm .. " dBm") or "", 32, 374, 14, c.dim)
    signal_bars(176, 290, 24, 20, S.wifi.dbm)
  else
    ui.text("Not connected", 32, 346, 20, c.dim, nil, nil, true)
  end

  ui.card(228, 280, 396, 124)
  label("BATTERY", 244, 294)
  local b = S.battery
  if b then
    local charging = b.status == "Charging"
    local color = charging and c.green or (b.pct <= 15 and c.red or (b.pct <= 30 and c.amber or c.text))
    ui.text(b.pct .. "%", 244, 316, 40, color, nil, nil, true)
    ui.bar(244, 372, 116, 6, b.pct / 100, charging and c.green or (b.pct <= 30 and color or c.accent))
    ui.text(b.status, 244, 382, 14, c.dim)
    if b.watts then
      local x = 388
      ui.text(string.format("%.1f W", b.watts), x, 300, 26, charging and c.green or c.text, "right", 220, true)
      ui.text(b.out and "from the battery" or (charging and "into the battery" or "on the charger"), x, 332, 14, c.dim, "right", 220)
      power_graph(x, 356, 220, 36, S.power_hist or {}, charging and c.green or c.accent)
    end
  else
    ui.text("none", 244, 330, 32, c.dim)
  end
end

local function playing(S)
  local p = S.play
  if not p then
    ui.clock(S.clock, 0, 70, 130, c.text, 640)
    ui.text(S.date, 0, 226, 28, c.dim, "center", 640)
    ui.text("Nothing running", 0, 300, 22, c.dim, "center", 640)
    return
  end
  if p.art then
    local iw, ih = p.art:getDimensions()
    local scale = math.max(640 / iw, 250 / ih)
    lg.setScissor(0, 0, 640, 250)
    lg.setColor(1, 1, 1)
    lg.draw(p.art, (640 - iw * scale) / 2, (250 - ih * scale) / 2, 0, scale, scale)
    lg.setScissor()
  else
    ui.set(c.card)
    lg.rectangle("fill", 0, 0, 640, 250)
    ui.text((p.name:sub(1, 1)):upper(), 0, 40, 130, c.raised, "center", 640, true)
  end
  lg.setColor(1, 1, 1)
  lg.draw(fade_image(), 0, 170, 0, 640, 80 / 64)
  local font = ui.font(34, true)
  ui.text(ui.fit(font, p.name, 608), 16, 262, 34, c.text, nil, nil, true)
  label("THIS SESSION", 16, 322)
  ui.text(ui.duration(S.now_wall - p.since), 16, 344, 44, c.green, nil, nil, true)
end

-- RK3568 has soc-thermal and gpu-thermal.
local function temp(S, kind)
  for _, t in ipairs(S.temps or {}) do
    local n = t.name:lower()
    if (kind == "gpu") == (n:find("gpu") ~= nil) and (kind == "gpu" or n:find("soc") or n:find("cpu")) then return t.c end
  end
end

local function head(S, kind, text, color, y)
  ui.text(text, 32, y, 16, color, "right", 268)
  local t = temp(S, kind)
  if t then
    local w = ui.font(16):getWidth(text)
    ui.text(string.format("%.0f°C", t), 32, y, 16, t >= 80 and c.red or (t >= 70 and c.amber or c.text), "right", 268 - w - 14)
  end
end

local function cpu_card(S)
  ui.card(16, 16, 300, 150)
  label("CPU", 32, 28)
  head(S, "cpu", S.cpu_mhz and (math.floor(S.cpu_mhz) .. " MHz") or "", c.dim, 25)
  for i = 1, 4 do
    local pct = S.cpu and S.cpu[i] or 0
    local y = 52 + (i - 1) * 25
    ui.text(tostring(i - 1), 32, y - 2, 16, c.dim)
    ui.bar(52, y + 6, 190, 6, pct / 100, pct > 85 and c.amber or c.accent)
    ui.text(math.floor(pct + 0.5) .. "%", 246, y - 2, 16, c.text, "right", 54)
  end
end

local function fps_card(S)
  ui.card(328, 16, 296, 388)
  label("FRAME RATE", 344, 28)
  local f = S.fps
  if f.state == "live" then
    local fps = f.shown or f.fps or 0
    local color = fps >= 50 and c.green or (fps >= 25 and c.amber or c.red)
    if #f.ring == 0 then
      ui.text("-", 344, 40, 96, c.dim, nil, nil, true)
    else
      ui.text(string.format("%.0f", fps), 344, 40, 96, color, nil, nil, true)
    end
    local note
    if #f.ring == 0 then
      note = "waiting for the first frame"
    elseif f.wait then
      note = string.format("no new frame for %d s", f.wait)
    else
      note = string.format("avg %.1f ms   p95 %.1f ms", f.avg, f.p95)
    end
    ui.text(note, 344, 150, 16, c.dim)
    local x, y, w, h, top = 344, 184, 220, 200, 50
    for _, t in ipairs({100, 200, 500, 1000, 2000}) do
      if (f.p95 or 0) > top then top = t end
    end
    ui.shape(x, y, w, h, 2, c.bg)
    for _, ms in ipairs({top / 3, top * 2 / 3}) do
      ui.set(c.line)
      lg.line(x, y + h - h * ms / top, x + w, y + h - h * ms / top)
      ui.text(string.format("%.0f ms", ms), x + w + 6, y + h - h * ms / top - 8, 13, c.dim)
    end
    local pts, n = {}, #f.ring
    if n >= 2 then
      for i, ms in ipairs(f.ring) do
        pts[#pts + 1] = x + w * (i - 1) / (n - 1)
        pts[#pts + 1] = y + h - h * math.min(ms, top) / top
      end
      ui.set(c.accent)
      lg.setLineWidth(2)
      lg.line(pts)
      lg.setLineWidth(1)
    end
  else
    local msg = {
      overlay = {"Overlay is on", "It shows the frame rate. Turn it off in Controls to graph it here."},
      noqueue = {"No frame data", "The performance overlay is not running."},
      idle = {"No frames yet", "Start a game."},
      off = {"-", ""},
    }
    local m = msg[f.state] or msg.idle
    ui.text(m[1], 344, 150, 30, c.text, nil, nil, true)
    lg.setFont(ui.font(18))
    ui.set(c.dim)
    lg.printf(m[2], 344, 196, 264)
  end
end

local function perf(S)
  cpu_card(S)

  ui.card(16, 178, 300, 76)
  label("GPU CLOCK", 32, 190)
  if S.gpu then
    head(S, "gpu", math.floor(S.gpu.mhz) .. " / " .. math.floor(S.gpu.max_mhz) .. " MHz", c.text, 188)
    ui.bar(32, 226, 268, 6, S.gpu.mhz / S.gpu.max_mhz, c.accent)
  else
    head(S, "gpu", "n/a", c.dim, 188)
  end

  ui.card(16, 266, 300, 76)
  label("MEMORY", 32, 278)
  if S.mem then
    ui.text(ui.bytes(S.mem.used) .. " / " .. ui.bytes(S.mem.total), 32, 276, 16, c.text, "right", 268)
    ui.bar(32, 314, 268, 6, S.mem.used / S.mem.total, S.mem.used / S.mem.total > 0.85 and c.red or c.accent)
  else
    ui.text("n/a", 32, 276, 16, c.dim, "right", 268)
  end

  ui.card(16, 354, 300, 50)
  label("POWER", 32, 372)
  local b = S.battery
  local profile
  for _, p in ipairs(S.dd.profiles or {}) do
    if p.id == S.dd.active then profile = p.name end
  end
  if profile then ui.text(profile, 92, 372, 13, c.dim) end
  if b and b.watts and b.out then
    ui.text(string.format("%.1f W", b.watts), 32, 365, 20, c.text, "right", 268, true)
  elseif b and b.watts then
    ui.text("on charger", 32, 368, 16, c.dim, "right", 268)
  else
    ui.text("n/a", 32, 368, 16, c.dim, "right", 268)
  end

  fps_card(S)
end

local function downloads(S)
  local list = S.downloads or {}
  if #list == 0 then
    ui.text("No downloads", 0, 170, 36, c.dim, "center", 640, true)
    ui.text("Steam is not downloading or updating anything.", 0, 224, 18, c.dim, "center", 640)
    return
  end
  for i = 1, math.min(3, #list) do
    local d = list[i]
    local y = 16 + (i - 1) * 128
    ui.card(16, y, 608, 116)
    local font = ui.font(24, true)
    ui.text(ui.fit(font, d.name, 576), 32, y + 12, 24, c.text, nil, nil, true)
    ui.bar(32, y + 56, 576, 10, d.done / d.total, d.state == "Paused" and c.amber or c.accent)
    local line = string.format("%d%%   %s of %s   %s", math.floor(100 * d.done / d.total), ui.bytes(d.done), ui.bytes(d.total), d.state)
    if d.rate and d.rate > 0 then line = line .. string.format("   %.1f MB/s", d.rate / 2 ^ 20) end
    ui.text(line, 32, y + 80, 16, c.dim)
  end
  if #list > 3 then ui.text("+" .. (#list - 3) .. " more", 0, 382, 18, c.dim, "right", 624) end
end

local function slider_card(s, title, value, frac, color, dimmed, shown)
  local y = s.y - 70
  ui.card(16, y, 608, 104)
  label(title, 32, y + 14)
  ui.text(value, 432, y + 8, 28, shown and c.text or c.dim, "right", 176, true)
  ui.slider(s.x, s.y, s.w, frac, color, dimmed)
end

local function toggle_row(b, title, sub, on, disabled, pressed)
  ui.shape(b.x, b.y, b.w, b.h, ui.radius, pressed and c.raised or c.card)
  ui.text(ui.fit(ui.font(18, true), title, b.w - 104), b.x + 16, b.y + (sub and 13 or 23), 18, disabled and c.dim or c.text, nil, nil, true)
  if sub then ui.text(sub, b.x + 16, b.y + 38, 14, c.dim) end
  ui.toggle(b.x + b.w - 16 - 56, b.y + (b.h - 32) / 2, on, disabled)
end

local STICK_R = 112
local sticks = {left = {cx = 168, label = "LEFT STICK"}, right = {cx = 472, label = "RIGHT STICK"}}

local function stick(S, side)
  local p, cy = sticks[side], 232
  local live = S.cal.sticks and S.cal.sticks[side]
  label(p.label, p.cx - STICK_R, cy - STICK_R - 30)
  ui.circle(p.cx, cy, STICK_R, c.card)
  if live then
    -- The reach so far: a quarter ellipse per quadrant through the farthest point on each axis.
    local pts = {}
    for i = 0, 63 do
      local a = i * math.pi / 32
      local dx, dy = math.cos(a), math.sin(a)
      local rx = math.min(1, dx >= 0 and math.max(live.x[2], 0) or -math.min(live.x[1], 0))
      local ry = math.min(1, dy >= 0 and math.max(live.y[2], 0) or -math.min(live.y[1], 0))
      pts[#pts + 1] = p.cx + dx * rx * STICK_R
      pts[#pts + 1] = cy + dy * ry * STICK_R
    end
    ui.set(c.accent, 0.22)
    lg.polygon("fill", pts)
  end
  ui.set(c.line)
  lg.setLineWidth(2)
  lg.line(p.cx - STICK_R, cy, p.cx + STICK_R, cy)
  lg.line(p.cx, cy - STICK_R, p.cx, cy + STICK_R)
  lg.circle("line", p.cx, cy, STICK_R)
  lg.setLineWidth(1)
  if live then
    local x = p.cx + math.max(-1, math.min(1, live.at[1])) * STICK_R
    local y = cy + math.max(-1, math.min(1, live.at[2])) * STICK_R
    ui.circle(x, y, 14, c.accent, 0.35)
    ui.circle(x, y, 8, c.accent)
  end
end

local function calibration(S)
  local cal = S.cal
  local final = cal.phase == "done" or cal.phase == "failed"
  ui.text(cal.message or "", 0, 18, 22, cal.phase == "failed" and c.amber or c.text, "center", 640, true)
  local sub = cal.detail or (not final and cal.left and string.format("%d s", math.ceil(cal.left)))
  if sub then ui.text(ui.fit(ui.font(16), sub, 608), 16, 52, 16, c.sub, "center", 608) end
  stick(S, "left")
  stick(S, "right")
  if final then ui.text("Tap to close", 0, 372, 16, c.dim, "center", 640) end
end

local function controls(S)
  if S.cal then return calibration(S) end
  local pct = S.bright and math.floor(100 * S.bright.cur / S.bright.max + 0.5) or 0
  slider_card(M.sliders[1], "BRIGHTNESS", S.bright and (pct .. "%") or "-", pct / 100, c.accent, false, S.bright)
  local muted = S.volume and S.volume.muted
  slider_card(M.sliders[2], "VOLUME", S.volume and (muted and "Muted" or (S.volume.pct .. "%")) or "-", S.volume and S.volume.pct / 100 or 0, c.accent, muted, S.volume)

  for _, b in ipairs(M.controls) do
    local pressed = S.pressed == b.id
    if b.id == "mute" then
      toggle_row(b, "Mute", nil, muted, false, pressed)
    elseif b.id == "overlay" then
      local o = S.overlay
      toggle_row(b, "Performance overlay", not o.available and "Not running" or nil, o.available and o.shown, not o.available, pressed)
    elseif b.id == "shot" then
      ui.button(b, "Screenshot", pressed, 20)
    elseif b.id == "calibrate" then
      ui.button(b, "Calibrate sticks", pressed, 20)
    else
      ui.button(b, "", pressed)
      ui.set(pressed and c.card or {0.863, 0.871, 0.875})
      local cx, cy = b.x + b.w / 2, b.y + b.h / 2
      lg.rectangle("fill", cx - 8, cy - 1, 16, 3)
      if b.label == "+" then lg.rectangle("fill", cx - 1, cy - 8, 3, 16) end
    end
  end
  if S.toast then
    local font = ui.font(16)
    local w = font:getWidth(S.toast.text) + 32
    ui.shape((640 - w) / 2, 380, w, 32, 16, c.raised)
    ui.text(S.toast.text, 0, 386, 16, c.text, "center", 640)
  end
end

local function trackpads(S)
  local pads = S.pads
  for _, side in ipairs({"L", "R"}) do
    local r = side == "L" and geom.left or geom.right
    label(side == "L" and "LEFT TRACKPAD" or "RIGHT TRACKPAD", r.x, 16)
    ui.shape(r.x, r.y, r.w, r.h, 12, pads[side] and c.raised or c.card)
    ui.set(c.line)
    lg.setLineWidth(2)
    lg.circle("line", r.x + r.w / 2, r.y + r.h / 2, 44)
    lg.setLineWidth(1)
  end
  for _, t in pairs(S.touches) do
    local r = t.x < geom.split and geom.left or geom.right
    if t.y < geom.strip then
      local x = math.max(r.x, math.min(r.x + r.w, t.x))
      local y = math.max(r.y, math.min(r.y + r.h, t.y))
      ui.circle(x, y, 18, c.accent, 0.35)
      ui.circle(x, y, 10, c.accent)
    end
  end
  if pads.state == "error" then
    ui.text("Trackpads unavailable", 0, 350, 20, c.amber, "center", 640, true)
    ui.text(pads.err or "", 0, 378, 15, c.dim, "center", 640)
  else
    ui.text("Steam sees these as the Steam Deck's trackpads.", 0, 350, 16, pads.state == "ready" and c.sub or c.dim, "center", 640)
    ui.text("Tap to click. Tap, then touch and hold to drag.", 0, 376, 16, c.dim, "center", 640)
  end
end

local pages = {status, playing, perf, downloads, controls, trackpads, settings.draw}

-- A full-window fill costs a tiled GPU; the caller clears to the background colour, which costs nothing.
function M.draw(S)
  pages[S.page](S)
  tab_bar(S)
end

return M
