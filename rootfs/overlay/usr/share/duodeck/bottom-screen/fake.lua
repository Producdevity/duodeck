-- SPDX-License-Identifier: GPL-3.0-or-later
-- Invented readings for the screenshots (DUODECK_BOTTOM_SHOT). Nothing here is read from a device.
local M = {}

M.names = {"status", "playing", "idle", "perf", "perf-overlay", "perf-nodata", "downloads", "downloads-empty", "controls", "controls-muted", "trackpads", "trackpads-error"}

local function art()
  local w, h = 960, 310
  local d = love.image.newImageData(w, h)
  d:mapPixel(function(x, y)
    local t, v = x / w, y / h
    local dx, dy = (x - 700) / 200, (y - 150) / 120
    local sun = math.max(0, 1 - math.sqrt(dx * dx + dy * dy))
    return 0.08 + 0.22 * (1 - v) + 0.9 * sun, 0.10 + 0.25 * t * (1 - v) + 0.6 * sun, 0.22 + 0.35 * (1 - t) + 0.2 * sun, 1
  end)
  return love.graphics.newImage(d)
end

local function ring()
  local out = {}
  for i = 1, 120 do
    out[i] = 33.3 + 3 * math.sin(i / 5) + (i % 23 == 0 and 14 or 0) + (i % 7) * 0.4
  end
  return out
end

local pages = {
  status = 1, playing = 2, idle = 2, perf = 3, ["perf-overlay"] = 3, ["perf-nodata"] = 3, downloads = 4, ["downloads-empty"] = 4, controls = 5, ["controls-muted"] = 5,
  trackpads = 6, ["trackpads-error"] = 6,
}

function M.apply(S, name)
  S.page = pages[name]
  S.now_wall = 100000
  S.clock, S.date = "12:47 PM", "Friday, 27 November"
  S.battery = {pct = 64, status = "Charging"}
  S.wifi = {iface = "wlan0", dbm = -58, ssid = "Home network"}
  S.volume = {pct = 45, muted = name == "controls-muted"}
  S.bright = {cur = 140, max = 255}
  S.play = nil
  if name ~= "idle" then
    S.play = {appid = 2379780, name = "Balatro", since = S.now_wall - 47 * 60, art = name == "playing" and art() or nil}
    if name == "status" then S.play.art = nil end
  end
  S.cpu = {38, 61, 22, 74}
  S.cpu_mhz = 1416
  S.gpu = {mhz = 600, max_mhz = 800}
  S.mem = {total = 2.9 * 2 ^ 30, used = 1.7 * 2 ^ 30, swap = 0}
  S.temps = {{name = "soc-thermal", c = 61.2}, {name = "gpu-thermal", c = 58.9}}
  if name == "perf-nodata" then S.gpu, S.temps = nil, {} end
  S.overlay = {available = name ~= "controls-muted", shown = name == "perf-overlay"}
  S.fps = {state = name == "perf-overlay" and "overlay" or "live", fps = 29.8, avg = 33.6, p95 = 41.2, ring = ring()}
  S.downloads = {}
  if name == "downloads" then
    S.downloads = {
      {id = 1, name = "Hades", total = 14.1 * 2 ^ 30, done = 9.2 * 2 ^ 30, state = "Downloading", rate = 5.4 * 2 ^ 20},
      {id = 2, name = "Celeste", total = 1.2 * 2 ^ 30, done = 0.1 * 2 ^ 30, state = "Waiting"},
      {id = 3, name = "Vampire Survivors", total = 300 * 2 ^ 20, done = 120 * 2 ^ 20, state = "Paused"},
    }
  end
  S.toast = name == "controls" and {text = "Saved duodeck-1764276420.png"} or nil
  S.pressed = name == "controls-muted" and "vol_plus" or nil
  S.pads = {state = "ready", R = name == "trackpads"}
  S.touches = {}
  if name == "trackpads" then
    S.touches = {{x = 118, y = 236}, {x = 512, y = 150}}
  elseif name == "trackpads-error" then
    S.pads = {state = "error", err = "cannot open /dev/uinput"}
  end
end

return M
