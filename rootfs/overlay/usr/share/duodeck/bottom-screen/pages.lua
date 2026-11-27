-- SPDX-License-Identifier: GPL-3.0-or-later
-- The five pages and their touch targets. draw(S) paints the page S.page; S is main.lua's state.
local ui = require("ui")
local lg = love.graphics
local c = ui.color

local M = {}

M.tabs = {"STATUS", "PLAYING", "PERF", "DOWNLOADS", "CONTROLS"}
M.tab_rects = {}
for i = 1, #M.tabs do
  M.tab_rects[i] = {x = (i - 1) * 128, y = 416, w = 128, h = 64}
end

-- Held buttons with repeat = true fire again while they are pressed.
M.controls = {
  {id = "bright_minus", label = "-", x = 32, y = 56, w = 96, h = 64, repeat_ = true},
  {id = "bright_plus", label = "+", x = 496, y = 56, w = 96, h = 64, repeat_ = true},
  {id = "vol_minus", label = "-", x = 32, y = 188, w = 96, h = 64, repeat_ = true},
  {id = "vol_plus", label = "+", x = 496, y = 188, w = 96, h = 64, repeat_ = true},
  {id = "mute", x = 16, y = 280, w = 194, h = 104, size = 28},
  {id = "shot", x = 223, y = 280, w = 194, h = 104, size = 28},
  {id = "overlay", x = 430, y = 280, w = 194, h = 104, size = 28},
}

local function label(text, x, y)
  ui.text(text, x, y, 16, c.dim, nil, nil, true)
end

local function tab_bar(S)
  ui.set(c.card)
  lg.rectangle("fill", 0, 416, 640, 64)
  for i, name in ipairs(M.tabs) do
    local r = M.tab_rects[i]
    local on = i == S.page
    if on then
      ui.set(c.raised)
      lg.rectangle("fill", r.x, r.y, r.w, r.h)
      ui.set(c.teal)
      lg.rectangle("fill", r.x, r.y, r.w, 4)
    end
    ui.text(name, r.x, r.y + 23, 15, on and c.teal or c.dim, "center", r.w, true)
  end
end

local function signal_bars(x, y, dbm)
  local lit = 0
  if dbm then lit = dbm >= -55 and 4 or dbm >= -65 and 3 or dbm >= -75 and 2 or dbm >= -85 and 1 or 0 end
  for i = 1, 4 do
    ui.set(i <= lit and c.teal or c.raised)
    local h = 8 + i * 8
    lg.rectangle("fill", x + (i - 1) * 16, y + 40 - h, 11, h, 3, 3)
  end
end

local function status(S)
  ui.card(16, 16, 388, 140)
  ui.text(S.clock, 32, 18, 96, c.text, nil, nil, true)
  ui.text(S.date, 36, 122, 22, c.dim)

  ui.card(416, 16, 208, 140)
  label("BATTERY", 432, 30)
  if S.battery then
    local b = S.battery
    local charging = b.status == "Charging"
    local color = charging and c.green or (b.pct <= 15 and c.red or (b.pct <= 30 and c.amber or c.text))
    ui.text(b.pct .. "%", 432, 52, 52, color, nil, nil, true)
    ui.bar(432, 116, 176, 12, b.pct / 100, charging and c.green or color)
    ui.text(b.status, 432, 130, 16, c.dim)
  else
    ui.text("none", 432, 62, 32, c.dim)
  end

  ui.card(16, 168, 304, 112)
  label("WI-FI", 32, 182)
  if S.wifi then
    local font = ui.font(26, true)
    local name = S.wifi.ssid or "Connected"
    ui.text(ui.fit(font, name, 272), 32, 222, 26, c.text, nil, nil, true)
    ui.text(S.wifi.dbm and (S.wifi.dbm .. " dBm") or "", 32, 252, 18, c.dim)
    signal_bars(244, 178, S.wifi.dbm)
  else
    ui.text("Not connected", 32, 222, 26, c.dim, nil, nil, true)
  end

  ui.card(336, 168, 288, 112)
  label("VOLUME", 352, 182)
  if S.volume then
    ui.text(S.volume.muted and "Muted" or (S.volume.pct .. "%"), 352, 202, 40, S.volume.muted and c.amber or c.text, nil, nil, true)
    ui.bar(352, 256, 256, 12, S.volume.pct / 100, S.volume.muted and c.dim or c.teal)
  else
    ui.text("-", 352, 206, 40, c.dim)
  end

  ui.card(16, 292, 304, 112)
  label("BRIGHTNESS", 32, 306)
  if S.bright then
    local pct = math.floor(100 * S.bright.cur / S.bright.max + 0.5)
    ui.text(pct .. "%", 32, 326, 40, c.text, nil, nil, true)
    ui.bar(32, 380, 272, 12, pct / 100, c.amber)
  else
    ui.text("-", 32, 330, 40, c.dim)
  end

  ui.card(336, 292, 288, 112)
  label("NOW PLAYING", 352, 306)
  local name = S.play and S.play.name or "Nothing running"
  local font = ui.font(24, true)
  ui.text(ui.fit(font, name, 256), 352, 336, 24, S.play and c.text or c.dim, nil, nil, true)
  if S.play then ui.text(ui.duration(S.now_wall - S.play.since), 352, 368, 18, c.teal) end
end

local function playing(S)
  local p = S.play
  if not p then
    ui.text(S.clock, 0, 70, 130, c.text, "center", 640, true)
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
    ui.card(0, 0, 640, 250, c.card)
    ui.text((p.name:sub(1, 1)):upper(), 0, 40, 130, c.raised, "center", 640, true)
  end
  local font = ui.font(34, true)
  ui.text(ui.fit(font, p.name, 608), 16, 264, 34, c.text, nil, nil, true)
  ui.text("This session", 16, 322, 18, c.dim)
  ui.text(ui.duration(S.now_wall - p.since), 16, 348, 44, c.teal, nil, nil, true)
end

local function cpu_card(S)
  ui.card(16, 16, 300, 150)
  label("CPU", 32, 28)
  if S.cpu_mhz then ui.text(math.floor(S.cpu_mhz) .. " MHz", 32, 24, 16, c.dim, "right", 268) end
  for i = 1, 4 do
    local pct = S.cpu and S.cpu[i] or 0
    local y = 52 + (i - 1) * 25
    ui.text(tostring(i - 1), 32, y - 2, 16, c.dim)
    ui.bar(52, y + 3, 190, 12, pct / 100, pct > 85 and c.amber or c.teal)
    ui.text(math.floor(pct + 0.5) .. "%", 246, y - 2, 16, c.text, "right", 54)
  end
end

local function fps_card(S)
  ui.card(328, 16, 296, 388)
  label("FRAME RATE", 344, 28)
  local f = S.fps
  if f.state == "live" and f.fps then
    local color = f.fps >= 50 and c.green or (f.fps >= 25 and c.amber or c.red)
    ui.text(string.format("%.0f", f.fps), 344, 40, 96, color, nil, nil, true)
    ui.text(string.format("avg %.1f ms   p95 %.1f ms", f.avg, f.p95), 344, 150, 16, c.dim)
    local x, y, w, h, top = 344, 184, 220, 200, 50
    ui.set(c.raised)
    lg.rectangle("fill", x, y, w, h, 8, 8)
    for _, ms in ipairs({16.7, 33.3}) do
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
      ui.set(c.teal)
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
    ui.text(math.floor(S.gpu.mhz) .. " / " .. math.floor(S.gpu.max_mhz) .. " MHz", 32, 190, 16, c.text, "right", 268)
    ui.bar(32, 224, 268, 14, S.gpu.mhz / S.gpu.max_mhz, c.amber)
  else
    ui.text("n/a", 32, 190, 16, c.dim, "right", 268)
  end

  ui.card(16, 266, 300, 76)
  label("MEMORY", 32, 278)
  if S.mem then
    ui.text(ui.bytes(S.mem.used) .. " / " .. ui.bytes(S.mem.total), 32, 278, 16, c.text, "right", 268)
    ui.bar(32, 312, 268, 14, S.mem.used / S.mem.total, S.mem.used / S.mem.total > 0.85 and c.red or c.teal)
  else
    ui.text("n/a", 32, 278, 16, c.dim, "right", 268)
  end

  ui.card(16, 354, 300, 50)
  local x = 32
  if #(S.temps or {}) == 0 then ui.text("No temperature sensors", 32, 370, 18, c.dim) end
  for _, t in ipairs(S.temps or {}) do
    local name = t.name:lower():find("gpu") and "GPU" or ((t.name:lower():find("soc") or t.name:lower():find("cpu")) and "CPU" or t.name)
    local text = string.format("%s %.0f°C", name, t.c)
    ui.text(text, x, 369, 20, t.c >= 80 and c.red or (t.c >= 70 and c.amber or c.text), nil, nil, true)
    x = x + ui.font(20, true):getWidth(text) + 18
  end

  fps_card(S)
end

local function downloads(S)
  local list = S.downloads or {}
  if #list == 0 then
    ui.text("No downloads", 0, 170, 36, c.dim, "center", 640, true)
    ui.text("Steam is not downloading or updating anything.", 0, 224, 20, c.dim, "center", 640)
    return
  end
  for i = 1, math.min(3, #list) do
    local d = list[i]
    local y = 16 + (i - 1) * 128
    ui.card(16, y, 608, 116)
    local font = ui.font(26, true)
    ui.text(ui.fit(font, d.name, 576), 32, y + 12, 26, c.text, nil, nil, true)
    ui.bar(32, y + 56, 576, 14, d.done / d.total, d.state == "Paused" and c.amber or c.teal)
    local line = string.format("%d%%   %s of %s   %s", math.floor(100 * d.done / d.total), ui.bytes(d.done), ui.bytes(d.total), d.state)
    if d.rate and d.rate > 0 then line = line .. string.format("   %.1f MB/s", d.rate / 2 ^ 20) end
    ui.text(line, 32, y + 80, 18, c.dim)
  end
  if #list > 3 then ui.text("+" .. (#list - 3) .. " more", 0, 400 - 20, 18, c.dim, "right", 624) end
end

local function controls(S)
  ui.card(16, 16, 608, 120)
  label("BRIGHTNESS", 32, 28)
  local pct = S.bright and math.floor(100 * S.bright.cur / S.bright.max + 0.5) or 0
  ui.text(S.bright and (pct .. "%") or "-", 432, 20, 28, c.text, "right", 160, true)
  ui.bar(144, 80, 336, 16, pct / 100, c.amber)

  ui.card(16, 148, 608, 120)
  label("VOLUME", 32, 160)
  local muted = S.volume and S.volume.muted
  ui.text(S.volume and (muted and "Muted" or (S.volume.pct .. "%")) or "-", 432, 152, 28, muted and c.amber or c.text, "right", 160, true)
  ui.bar(144, 212, 336, 16, S.volume and S.volume.pct / 100 or 0, muted and c.dim or c.teal)

  for _, b in ipairs(M.controls) do
    local label_text, color = b.label, nil
    if b.id == "mute" then
      label_text = muted and "Unmute" or "Mute"
    elseif b.id == "shot" then
      label_text = "Screenshot"
      color = c.teal
    elseif b.id == "overlay" then
      local o = S.overlay
      label_text = not o.available and "Overlay\nn/a" or (o.shown and "Overlay\nON" or "Overlay\nOFF")
      color = o.available and o.shown and c.green or nil
    end
    ui.button(b, label_text, S.pressed == b.id, color)
  end
  if S.toast then ui.text(S.toast.text, 0, 388, 18, c.teal, "center", 640) end
end

local pages = {status, playing, perf, downloads, controls}

function M.draw(S)
  ui.set(c.bg)
  lg.rectangle("fill", 0, 0, 640, 480)
  pages[S.page](S)
  tab_bar(S)
end

return M
