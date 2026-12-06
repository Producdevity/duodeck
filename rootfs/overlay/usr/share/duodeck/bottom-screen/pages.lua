-- SPDX-License-Identifier: GPL-3.0-or-later
local ui = require("ui")
local geom = require("padgeom")
local settings = require("settings")
local sticks = require("sticks")
local lg = love.graphics
local c = ui.color

local M = {HOME = 1, PERF = 2, CONTROLS = 3, TRACKPADS = 4, DUODECK = 5}

M.tabs = {"HOME", "PERFORMANCE", "CONTROLS", "TRACKPADS", "DUODECK"}
M.tab_rects = {}
for i = 1, #M.tabs do
  local x = math.floor((i - 1) * 640 / #M.tabs)
  M.tab_rects[i] = {x = x, y = 416, w = math.floor(i * 640 / #M.tabs) - x, h = 64}
end

M.calibrate_tool = "/usr/local/bin/duodeck-stick-calibrate"
local tool = io.open(M.calibrate_tool)
M.can_calibrate = tool ~= nil
if tool then tool:close() end

-- A stroke with round joins and ends, as the line icons of Steam's UI have.
local function outline(points)
  lg.line(points)
  for i = 1, #points, 2 do lg.circle("fill", points[i], points[i + 1], 1) end
end

local icons = {
  function(x, y)
    outline({x - 11, y + 0.5, x, y - 10, x + 11, y + 0.5})
    outline({x - 8, y - 2.5, x - 8, y + 10, x - 4, y + 10, x - 4, y + 3, x + 4, y + 3, x + 4, y + 10, x + 8, y + 10, x + 8, y - 2.5})
  end,
  function(x, y)
    lg.rectangle("fill", x - 9, y + 1, 5, 9, 1, 1)
    lg.rectangle("fill", x - 2, y - 5, 5, 15, 1, 1)
    lg.rectangle("fill", x + 5, y - 10, 5, 20, 1, 1)
  end,
  function(x, y)
    lg.line(x - 10, y - 5, x + 10, y - 5)
    lg.line(x - 10, y + 5, x + 10, y + 5)
    lg.circle("fill", x + 3, y - 5, 4)
    lg.circle("fill", x - 4, y + 5, 4)
  end,
  function(x, y)
    lg.rectangle("line", x - 12, y - 7, 10, 14, 2, 2)
    lg.rectangle("line", x + 2, y - 7, 10, 14, 2, 2)
  end,
  function(x, y)
    lg.rectangle("line", x - 8, y - 11, 16, 9, 2, 2)
    lg.rectangle("line", x - 8, y + 2, 16, 9, 2, 2)
    lg.circle("fill", x, y + 6.5, 1.5)
  end,
}

local function tab_bar(S)
  ui.set(c.bg)
  lg.rectangle("fill", 0, 416, 640, 64)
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
    icons[i](r.x + r.w / 2, r.y + 23)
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

local function battery_glyph(x, y, pct, charging, color)
  ui.set(c.dim)
  lg.setLineWidth(1.5)
  lg.rectangle("line", x + 0.75, y + 0.75, 24.5, 12.5, 2, 2)
  lg.setLineWidth(1)
  lg.rectangle("fill", x + 26, y + 4, 2.5, 5, 1, 1)
  local w = math.floor(20 * math.max(0, math.min(1, pct / 100)) + 0.5)
  if w > 0 then ui.shape(x + 3, y + 3, w, 8, 1, color) end
  if charging then
    ui.set(c.bg)
    lg.polygon("fill", x + 14, y + 1, x + 8, y + 8, x + 12, y + 8, x + 11, y + 13, x + 17, y + 5, x + 13, y + 5)
  end
end

local function battery_color(b)
  if b.status == "Charging" then return c.green end
  return b.pct <= 15 and c.red or (b.pct <= 30 and c.amber or c.text)
end

local function status_strip(S, show_clock)
  if S.wifi then
    signal_bars(16, 14, 20, 16, S.wifi.dbm)
    ui.text(ui.fit(ui.font(16), S.wifi.ssid or "Wi-Fi", 200), 46, 13, 16, c.sub)
  else
    ui.text("No Wi-Fi", 16, 13, 16, c.dim)
  end
  if show_clock then ui.text(S.clock, 0, 12, 18, c.text, "center", 640, true) end
  local b = S.battery
  if b then
    local charging = b.status == "Charging" or b.status == "Full"
    local color = battery_color(b)
    battery_glyph(596, 16, b.pct, charging, color)
    local pct = b.pct .. "%"
    local pw = ui.font(16, true):getWidth(pct)
    ui.text(pct, 588 - pw, 13, 16, color, nil, nil, true)
    if b.watts and b.out then
      ui.text(string.format("%.1f W", b.watts), 400, 13, 16, c.dim, "right", 178 - pw)
    end
  end
end

local fade
local function art_fade_gradient()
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

local function download_line(d)
  local pct = d.total > 0 and math.floor(100 * d.done / d.total) or nil
  local parts = {}
  if pct then parts[#parts + 1] = pct .. "%" end
  if d.state ~= "Downloading" then parts[#parts + 1] = d.state end
  if d.rate and d.rate > 0 then parts[#parts + 1] = string.format("%.1f MB/s", d.rate / 2 ^ 20) end
  return table.concat(parts, "   "), pct and pct / 100 or 0
end

local function download_row(d, y, h)
  ui.card(16, y, 608, h)
  local line, frac = download_line(d)
  local lw = ui.font(16):getWidth(line)
  ui.text(ui.fit(ui.font(18, true), d.name, 560 - lw), 32, y + 10, 18, c.text, nil, nil, true)
  ui.text(line, 32, y + 12, 16, c.dim, "right", 576)
  ui.bar(32, y + h - 14, 576, 4, frac, d.state == "Paused" and c.amber or c.accent)
end

local DL_ROW = 64

local function home_idle(S)
  status_strip(S, false)
  local list = S.downloads or {}
  local shown = math.min(#list, 3)
  local bottom = 408 - shown * DL_ROW
  local size = shown > 0 and 96 or 120
  local block = size + 44
  local y = math.floor(44 + (bottom - 44 - block) / 2)
  ui.clock(S.clock, 0, y, size, c.text, 640)
  ui.text(S.date, 0, y + size + 8, 24, c.dim, "center", 640)
  for i = 1, shown do
    local d = list[i]
    if i == 3 and #list > 3 then d = {name = (#list - 2) .. " more", total = 0, done = 0, state = "Waiting"} end
    download_row(d, bottom + (i - 1) * DL_ROW, DL_ROW - 8)
  end
end

local function fps_now(S)
  local f = S.fps
  return f.shown and #f.ring > 0 and f.shown or nil
end

local function cpu_avg(S)
  local n, sum = 0, 0
  for _, v in ipairs(S.cpu or {}) do n, sum = n + 1, sum + v end
  return n > 0 and sum / n or nil
end

M.tiles = {y = 328, h = 72}

local function home_playing(S)
  local p = S.play
  status_strip(S, true)
  local list = S.downloads or {}
  local block_bottom = M.tiles.y - 8
  if #list > 0 then
    download_row(list[1], M.tiles.y - 56, 48)
    block_bottom = M.tiles.y - 64
  end
  local name_y = block_bottom - 58
  local art_bottom = name_y - 6
  if p.art then
    local iw, ih = p.art:getDimensions()
    local h = art_bottom - 44
    local scale = math.max(640 / iw, h / ih)
    lg.setScissor(0, 44, 640, h)
    lg.setColor(1, 1, 1)
    lg.draw(p.art, (640 - iw * scale) / 2, 44 + (h - ih * scale) / 2, 0, scale, scale)
    lg.setScissor()
    lg.draw(art_fade_gradient(), 0, art_bottom - 64, 0, 640, 1)
  else
    ui.set(c.card)
    lg.rectangle("fill", 0, 44, 640, art_bottom - 44)
    ui.text((p.name:sub(1, 1)):upper(), 0, 44 + (art_bottom - 44 - 120) / 2, 100, c.raised, "center", 640, true)
  end
  ui.text(ui.fit(ui.font(28, true), p.name, 608), 16, name_y, 28, c.text, nil, nil, true)
  ui.text("Playing for " .. ui.duration(S.now_wall - p.since), 16, name_y + 36, 16, c.dim)

  local fps, cpu = fps_now(S), cpu_avg(S)
  local b = S.battery
  local tiles = {
    {"FPS", fps and string.format("%.0f", fps)},
    {"CPU", cpu and string.format("%.0f%%", cpu)},
    {"GPU", S.gpu_load and string.format("%.0f%%", S.gpu_load)},
    {"POWER", b and b.watts and b.out and string.format("%.1f W", b.watts) or (b and b.watts and "Plugged in")},
  }
  for i, t in ipairs(tiles) do
    local x = 16 + (i - 1) * 154
    ui.card(x, M.tiles.y, 146, M.tiles.h)
    ui.label(t[1], x + 14, M.tiles.y + 12)
    ui.text(t[2] or "-", x + 14, M.tiles.y + 30, t[2] and #t[2] > 6 and 20 or 28, t[2] and c.text or c.dim, nil, nil, true)
  end
end

local function home(S)
  if S.play then home_playing(S) else home_idle(S) end
end

-- RK3568 has soc-thermal and gpu-thermal.
local function temp(S, kind)
  for _, t in ipairs(S.temps or {}) do
    local n = t.name:lower()
    if (kind == "gpu") == (n:find("gpu") ~= nil) and (kind == "gpu" or n:find("soc") or n:find("cpu")) then return t.c end
  end
end

local function head(S, kind, text, x, y, w)
  ui.text(text, x, y, 14, c.dim, "right", w)
  local t = kind and temp(S, kind)
  if t then
    local tw = ui.font(14):getWidth(text)
    ui.text(string.format("%.0f°C", t), x, y, 14, t >= 80 and c.red or (t >= 70 and c.amber or c.sub), "right", w - tw - 10)
  end
end

local GUTTER = 52

local function fps_graph(f, x, y, w, h)
  local top = 50
  for _, t in ipairs({75, 100, 150, 250, 500, 1000, 2000}) do
    if (f.p95 or 0) * 1.25 > top then top = t end
  end
  ui.shape(x, y, w, h, 2, c.bg)
  local pw = w - GUTTER
  local marks = top <= 100 and {{1000 / 60, "60 fps"}, {1000 / 30, "30 fps"}} or {{top / 2, string.format("%.0f ms", top / 2)}}
  for _, m in ipairs(marks) do
    local gy = math.floor(y + h - h * m[1] / top) + 0.5
    ui.set(c.line)
    lg.line(x, gy, x + pw, gy)
    ui.text(m[2], x + pw, gy - 8, 12, c.note, "center", GUTTER)
  end
  local n = #f.ring
  if n < 2 then return end
  local pts = {}
  for i, ms in ipairs(f.ring) do
    pts[#pts + 1] = x + pw * (i - 1) / (n - 1)
    pts[#pts + 1] = y + h - h * math.min(ms, top) / top
  end
  ui.set(c.accent)
  lg.setLineWidth(2)
  lg.setLineJoin("bevel")
  lg.line(pts)
  lg.setLineJoin("miter")
  lg.setLineWidth(1)
end

local function fps_card(S)
  local x, y, w, h = 16, 16, 384, 264
  ui.card(x, y, w, h)
  ui.label("FRAME RATE", x + 16, y + 12)
  local f = S.fps
  if S.play then ui.text(ui.fit(ui.font(14), S.play.name, 220), x + w - 236, y + 10, 14, c.dim, "right", 220) end
  if not S.play or f.state == "nodata" then
    local msg = not S.play and "No game running" or "No frame data from gamescope"
    ui.text(msg, x, y + h / 2 - 14, 22, c.dim, "center", w, true)
    return
  end
  local fps = fps_now(S)
  ui.text(fps and string.format("%.0f", fps) or "-", x + 16, y + 30, 72, fps and c.text or c.dim, nil, nil, true)
  local note1, note2
  if not fps then
    note1 = "Waiting for a frame"
  elseif f.wait then
    note1 = string.format("No new frame for %d s", f.wait)
  else
    note1 = string.format("%.1f ms average", f.avg)
    note2 = f.low and string.format("%.0f fps 1%% low", f.low)
  end
  ui.text(note1, x + 180, y + 52, 16, c.sub)
  if note2 then ui.text(note2, x + 180, y + 76, 16, c.sub) end
  fps_graph(f, x + 16, y + 124, w - 32, h - 140)
end

local function cpu_card(S, x, y, w)
  ui.card(x, y, w, 128)
  ui.label("CPU", x + 14, y + 12)
  head(S, "cpu", S.cpu_mhz and (math.floor(S.cpu_mhz) .. " MHz") or "", x, y + 10, w - 14)
  for i = 1, 4 do
    local pct = S.cpu and S.cpu[i] or 0
    local ry = y + 40 + (i - 1) * 21
    ui.bar(x + 14, ry + 6, w - 76, 5, pct / 100, pct > 85 and c.amber or c.accent)
    ui.text(math.floor(pct + 0.5) .. "%", x, ry - 2, 14, c.sub, "right", w - 14)
  end
end

local function gpu_card(S, x, y, w)
  ui.card(x, y, w, 72)
  ui.label("GPU", x + 14, y + 12)
  head(S, "gpu", S.gpu and (math.floor(S.gpu.mhz) .. " MHz") or "", x, y + 10, w - 14)
  local load = S.gpu_load
  ui.bar(x + 14, y + 46, w - 76, 5, (load or 0) / 100, load and load > 85 and c.amber or c.accent)
  ui.text(load and (math.floor(load + 0.5) .. "%") or "-", x, y + 38, 14, c.sub, "right", w - 14)
end

local function mem_card(S, x, y, w)
  ui.card(x, y, w, 48)
  ui.label("MEMORY", x + 14, y + 12)
  local m = S.mem
  if m then
    ui.text(string.format("%.1f / %.1f GB", m.used / 2 ^ 30, m.total / 2 ^ 30), x, y + 10, 14, c.sub, "right", w - 14)
    ui.bar(x + 14, y + 36, w - 28, 4, m.used / m.total, m.used / m.total > 0.85 and c.red or c.accent)
  end
end

function M.perf_targets(S)
  local out = {}
  local profiles = S.power and S.power.profiles or {}
  local n = #profiles
  if n > 0 then
    local gap, w = 8, 400
    local sw = math.floor((w - gap * (n - 1)) / n)
    for i, p in ipairs(profiles) do
      out[#out + 1] = {id = "profile:" .. p.id, p = p, x = 32 + (i - 1) * (sw + gap), y = 328, w = sw, h = 56}
    end
  end
  out[#out + 1] = {id = "overlay", x = 460, y = 292, w = 164, h = 108}
  return out
end

local function power_card(S, targets)
  ui.card(16, 292, 432, 108)
  ui.label("POWER PROFILE", 32, 304)
  local b = S.battery
  if b and b.watts then
    local text = b.out and string.format("%.1f W now", b.watts) or "Plugged in"
    ui.text(text, 32, 302, 14, b.out and c.sub or c.green, "right", 400)
  end
  local p = S.power
  for _, t in ipairs(targets) do
    if t.p then
      local on = t.p.id == p.active
      local pressed = S.pressed == t.id
      ui.shape(t.x, t.y, t.w, t.h, ui.radius_button, pressed and c.text or (on and c.accent or c.button))
      local fg = pressed and c.card or c.text
      ui.text(ui.fit(ui.font(16, true), t.p.name, t.w - 12), t.x, t.y + 9, 16, fg, "center", t.w, true)
      local w = p.watts[t.p.id]
      ui.text(w and string.format("%.1f W in games", w) or "not measured", t.x, t.y + 32, 13, pressed and c.card or (on and c.text or c.dim), "center", t.w)
    end
  end
end

local function overlay_card(S, t)
  local o = S.overlay
  ui.shape(t.x, t.y, t.w, t.h, ui.radius, S.pressed == "overlay" and c.raised or c.card)
  ui.label("OVERLAY", t.x + 16, t.y + 12)
  ui.toggle(t.x + 16, t.y + 44, o.available and o.shown, not o.available)
  ui.text(not o.available and "Not running" or (o.shown and "Shown" or "Hidden"), t.x + 16, t.y + 82, 14, c.dim)
end

local function perf(S)
  fps_card(S)
  cpu_card(S, 412, 16, 212)
  gpu_card(S, 412, 152, 212)
  mem_card(S, 412, 232, 212)
  local targets = M.perf_targets(S)
  power_card(S, targets)
  overlay_card(S, targets[#targets])
end

local CARD_HEAD, ROW = 44, 56

function M.controls_layout(S)
  local L = {sliders = {}, buttons = {}, cards = {}}
  local function card(id, title, y, rows)
    local h = CARD_HEAD + ROW * #rows + 8
    L.cards[#L.cards + 1] = {id = id, title = title, y = y, h = h}
    for i, r in ipairs(rows) do
      local cy = y + CARD_HEAD + ROW * (i - 1) + ROW / 2
      r.x, r.y, r.w, r.cy = 104, cy, 424, cy
      r.hit = {x = 96, y = cy - ROW / 2, w = 528, h = ROW}
      L.sliders[#L.sliders + 1] = r
    end
    return y + h + 12
  end
  local rows = S.separate and {{id = "bright", screen = "top", title = "TOP"}, {id = "bright", screen = "bottom", title = "BOTTOM"}}
    or {{id = "bright", screen = "top", icon = "sun"}}
  local y = card("bright", "BRIGHTNESS", 16, rows)
  L.separate = {id = "separate", x = 392, y = 16, w = 232, h = CARD_HEAD}
  y = card("vol", "VOLUME", y, {{id = "vol", icon = "speaker"}})
  L.mute = {id = "mute", x = 24, y = y - 12 - 8 - ROW, w = 72, h = ROW}
  L.toast_y = y + (340 - y - 32) / 2
  if M.can_calibrate then
    L.buttons = {{id = "shot", label = "Screenshot", x = 16, y = 340, w = 296, h = 60}, {id = "calibrate", label = "Calibrate sticks", x = 328, y = 340, w = 296, h = 60}}
  else
    L.buttons = {{id = "shot", label = "Screenshot", x = 16, y = 340, w = 608, h = 60}}
  end
  return L
end

function M.slider_frac(s, x)
  return math.max(0, math.min(1, (x - s.x - 12) / (s.w - 24)))
end

local function sun(x, y, col)
  ui.circle(x, y, 6, col)
  ui.set(col)
  lg.setLineWidth(2)
  for i = 0, 7 do
    local a = i * math.pi / 4
    lg.line(x + math.cos(a) * 10, y + math.sin(a) * 10, x + math.cos(a) * 13, y + math.sin(a) * 13)
  end
  lg.setLineWidth(1)
end

local SPK_W, SPK_H, SPK_SS = 56, 40, 4
local SPK_STROKE, SPK_CX = 2.2, 23
local speaker_icons = {}

local function round_cap(x, y)
  lg.circle("fill", x, y, SPK_STROKE / 2, 16)
end

-- Rendered MSAA 4x at 4x size, then box-filtered by mipmaps: the window has no MSAA. Level 0-3 counts the waves; 4 is muted.
local function speaker_icon(level, col)
  local key = level .. ":" .. col[1] .. ":" .. col[2] .. ":" .. col[3]
  if speaker_icons[key] then return speaker_icons[key] end
  local w, h = SPK_W * SPK_SS, SPK_H * SPK_SS
  local ok, canvas = pcall(lg.newCanvas, w, h, {msaa = 4, mipmaps = "auto"})
  if not ok then canvas = lg.newCanvas(w, h, {mipmaps = "auto"}) end
  canvas:setFilter("linear", "linear")
  canvas:setMipmapFilter("linear", 0)
  local cy = SPK_H / 2
  lg.push("all")
  lg.setCanvas(canvas)
  lg.clear(0, 0, 0, 0)
  lg.origin()
  lg.scale(SPK_SS)
  ui.set(col)
  lg.polygon("fill", 8, cy - 6, 14, cy - 6, 14, cy + 6, 8, cy + 6)
  lg.polygon("fill", 13, cy - 6, SPK_CX, cy - 12, SPK_CX, cy + 12, 13, cy + 6)
  lg.setLineWidth(SPK_STROKE)
  lg.setLineJoin("bevel")
  if level == 4 then
    local x0, x1 = SPK_CX + 6, SPK_CX + 16
    lg.line(x0, cy - 5, x1, cy + 5)
    lg.line(x1, cy - 5, x0, cy + 5)
    for _, p in ipairs({{x0, cy - 5}, {x1, cy + 5}, {x1, cy - 5}, {x0, cy + 5}}) do round_cap(p[1], p[2]) end
  else
    for i = 1, level do
      local r = 4.4 + (i - 1) * 5.5
      local pts = {}
      for k = 0, 20 do
        local t = -0.8 + 1.6 * k / 20
        pts[#pts + 1] = SPK_CX + math.cos(t) * r
        pts[#pts + 1] = cy + math.sin(t) * r
      end
      lg.line(pts)
      round_cap(pts[1], pts[2])
      round_cap(pts[#pts - 1], pts[#pts])
    end
  end
  lg.pop()
  speaker_icons[key] = canvas
  return canvas
end

local function speaker(x, y, col, muted, pct)
  local level = muted and 4 or pct <= 0 and 0 or pct <= 33 and 1 or pct <= 66 and 2 or 3
  lg.setBlendMode("alpha", "premultiplied")
  lg.setColor(1, 1, 1, 1)
  lg.draw(speaker_icon(level, col), math.floor(x - 24 + 0.5), math.floor(y - SPK_H / 2 + 0.5), 0, 1 / SPK_SS)
  lg.setBlendMode("alpha")
end

local function bright_value(S, screen)
  local b = S.bright and S.bright[screen]
  return b and math.floor(100 * b.cur / b.max + 0.5) or nil
end

local STICK_R = 100
local STICK_Y = 214
local stick_at = {left = {cx = 168, label = "LEFT STICK"}, right = {cx = 472, label = "RIGHT STICK"}}
-- The gap between two edge sectors, in radians.
local SECTOR_GAP = 0.03

function M.cal_buttons()
  return {{id = "cal_start", label = "Calibrate", x = 16, y = 352, w = 296, h = 56}, {id = "cal_done", label = "Done", x = 328, y = 352, w = 296, h = 56}}
end

local function stick(S, side, testing)
  local p, cy = stick_at[side], STICK_Y
  local live = S.cal.sticks and S.cal.sticks[side]
  ui.label(p.label, p.cx - STICK_R, cy - STICK_R - 26)
  ui.circle(p.cx, cy, STICK_R, c.card)
  if live then
    -- How far the stick has reached in each direction: one triangle per edge sector, out to its farthest point.
    ui.set(c.accent, 0.22)
    local n = #live.reach
    local step = 2 * math.pi / n
    for i = 1, n do
      local r1, r2 = math.min(1, live.reach[i] or 0) * STICK_R, math.min(1, live.reach[i % n + 1] or 0) * STICK_R
      local a1, a2 = (i - 1) * step, i * step
      if r1 > 0 or r2 > 0 then
        lg.polygon("fill", p.cx, cy, p.cx + math.cos(a1) * r1, cy + math.sin(a1) * r1, p.cx + math.cos(a2) * r2, cy + math.sin(a2) * r2)
      end
    end
  end
  ui.set(c.line)
  lg.setLineWidth(2)
  lg.line(p.cx - STICK_R, cy, p.cx + STICK_R, cy)
  lg.line(p.cx, cy - STICK_R, p.cx, cy + STICK_R)
  lg.circle("line", p.cx, cy, STICK_R)
  if testing then
    local reached = live and sticks.edges(live) or {}
    local step = 2 * math.pi / sticks.SECTORS
    lg.setLineWidth(5)
    for i = 1, sticks.SECTORS do
      if reached[i] then ui.set(c.green) else ui.set(c.off, 0.6) end
      local a = (i - 1) * step
      lg.arc("line", "open", p.cx, cy, STICK_R, a - step / 2 + SECTOR_GAP, a + step / 2 - SECTOR_GAP)
    end
  end
  lg.setLineWidth(1)
  if live then
    local ax, ay = live.at[1], live.at[2]
    local r = math.sqrt(ax * ax + ay * ay)
    if r > 1 then ax, ay = ax / r, ay / r end
    local x, y = p.cx + ax * STICK_R, cy + ay * STICK_R
    ui.circle(x, y, 14, c.accent, 0.35)
    ui.circle(x, y, 8, c.accent)
    if testing then
      local text = string.format("X %d %%     Y %d %%", math.floor(live.at[1] * 100 + 0.5), math.floor(-live.at[2] * 100 + 0.5))
      ui.text(text, p.cx - STICK_R, cy + STICK_R + 8, 14, c.sub, "center", STICK_R * 2)
    end
  end
end

local function all_edges(S)
  for _, side in ipairs({"left", "right"}) do
    local live = S.cal.sticks and S.cal.sticks[side]
    if not live then return false end
    for _, reached in ipairs(sticks.edges(live)) do
      if not reached then return false end
    end
  end
  return true
end

local function calibration(S)
  local cal = S.cal
  local testing = cal.phase == "test"
  ui.text(cal.message or "", 0, 18, 22, cal.detail and c.amber or c.text, "center", 640, true)
  local sub, color = cal.detail, c.sub
  if not sub and S.hold_failure then
    sub, color = "Steam still gets the controls: " .. S.hold_failure, c.amber
  elseif not sub and testing then
    if not cal.sticks then
      sub = "Move a stick to start"
    elseif all_edges(S) then
      sub, color = "The whole edge reached", c.green
    else
      sub = "Roll both sticks around the whole edge"
    end
  elseif not sub and cal.left then
    sub = string.format("%d s", math.ceil(cal.left))
  end
  if sub then ui.text(ui.fit(ui.font(16), sub, 608), 16, 52, 16, color, "center", 608) end
  stick(S, "left", testing)
  stick(S, "right", testing)
  if testing then
    for _, b in ipairs(M.cal_buttons()) do ui.button(b, b.label, S.pressed == b.id, 20) end
  end
end

local function toast(S, y)
  if not S.toast then return end
  local font = ui.font(16)
  local w = font:getWidth(S.toast.text) + 32
  ui.shape((640 - w) / 2, y, w, 32, 16, c.raised)
  ui.text(S.toast.text, 0, y + 6, 16, c.text, "center", 640)
end

local function controls(S)
  if S.cal then return calibration(S) end
  local L = M.controls_layout(S)
  for _, cd in ipairs(L.cards) do
    ui.card(16, cd.y, 608, cd.h)
    ui.label(cd.title, 32, cd.y + 16)
  end
  local sep = L.separate
  ui.text("Separate screens", sep.x, sep.y + 14, 14, c.sub, "right", sep.w - 16 - 56 - 12)
  ui.toggle(sep.x + sep.w - 16 - 56, sep.y + 8, S.separate, false)
  local muted = S.volume and S.volume.muted
  for _, s in ipairs(L.sliders) do
    local pct, dim
    if s.id == "bright" then
      pct = bright_value(S, s.screen)
    else
      pct, dim = S.volume and S.volume.pct, muted
    end
    if s.title then
      ui.label(s.title, 32, s.cy - 7)
    elseif s.icon == "sun" then
      sun(60, s.cy, c.sub)
    end
    ui.slider(s.x, s.cy, s.w, (pct or 0) / 100, c.accent, dim)
    local value = pct and (pct .. "%") or "-"
    if s.id == "vol" and muted then value = "Muted" end
    ui.text(value, 528, s.cy - 13, 22, pct and not dim and c.text or c.dim, "right", 80, true)
  end
  local m = L.mute
  if S.pressed == "mute" then ui.shape(m.x + 8, m.y + 4, m.w - 16, m.h - 8, ui.radius, c.raised) end
  speaker(m.x + m.w / 2 - 2, m.y + m.h / 2, muted and c.dim or c.sub, muted, S.volume and S.volume.pct or 0)
  for _, b in ipairs(L.buttons) do ui.button(b, b.label, S.pressed == b.id, 20) end
  toast(S, L.toast_y)
end

local function trackpads(S)
  local pads = S.pads
  for _, side in ipairs({"L", "R"}) do
    local r = side == "L" and geom.left or geom.right
    ui.shape(r.x, r.y, r.w, r.h, 12, pads[side] and c.raised or c.card)
    ui.set(c.line)
    lg.setLineWidth(2)
    lg.circle("line", r.x + r.w / 2, r.y + r.h / 2, 44)
    lg.setLineWidth(1)
  end
  for _, t in pairs(S.touches) do
    local r = t.x < geom.pad_split_x and geom.left or geom.right
    if t.y < geom.strip_top_y then
      local x = math.max(r.x, math.min(r.x + r.w, t.x))
      local y = math.max(r.y, math.min(r.y + r.h, t.y))
      ui.circle(x, y, 18, c.accent, 0.35)
      ui.circle(x, y, 10, c.accent)
    end
  end
  if pads.state == "error" then
    ui.text("Trackpads unavailable: " .. (pads.err or ""), 0, 376, 15, c.amber, "center", 640)
  end
end

local pages = {home, perf, controls, trackpads, settings.draw}

-- A full-window fill costs a tiled GPU; the caller clears to the background colour, which costs nothing.
function M.draw(S)
  pages[S.page](S)
  tab_bar(S)
end

return M
