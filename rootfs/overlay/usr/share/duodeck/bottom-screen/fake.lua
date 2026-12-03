-- SPDX-License-Identifier: GPL-3.0-or-later
-- Invented readings for the screenshots (DUODECK_BOTTOM_SHOT). Nothing here is read from a device.
local M = {}

M.names = {
  "status", "status-discharging", "playing", "idle", "perf", "perf-stall", "perf-loading", "perf-slow", "perf-charger", "perf-overlay", "perf-nodata", "downloads",
  "downloads-empty", "controls", "controls-muted", "controls-calibrate", "controls-calibrated", "controls-calibrate-failed", "trackpads", "trackpads-error", "duodeck", "duodeck-emulators", "duodeck-job",
  "duodeck-end", "duodeck-focus", "duodeck-loading", "duodeck-error", "duodeck-artwork", "duodeck-keyboard", "duodeck-keyboard-secret",
}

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

local function ring(base)
  base = base or 33.3
  local out = {}
  for i = 1, 120 do
    out[i] = base + 3 * math.sin(i / 5) + (i % 23 == 0 and 14 or 0) + (i % 7) * 0.4
  end
  return out
end

local pages = {
  status = 1, ["status-discharging"] = 1, playing = 2, idle = 2, perf = 3, ["perf-stall"] = 3, ["perf-loading"] = 3, ["perf-slow"] = 3, ["perf-charger"] = 3, ["perf-overlay"] = 3,
  ["perf-nodata"] = 3, downloads = 4, ["downloads-empty"] = 4, controls = 5, ["controls-muted"] = 5, ["controls-calibrate"] = 5, ["controls-calibrated"] = 5, ["controls-calibrate-failed"] = 5, trackpads = 6, ["trackpads-error"] = 6,
}
for _, n in ipairs(M.names) do
  if n:find("^duodeck") then pages[n] = 7 end
end

local function builtin(v) return {version = "builtin", upstream_version = v, builtin = true} end

-- What `duodeck-emulators --json overview` returns on the device, trimmed to the fields the page reads.
local function emulators()
  local function e(id, name, cur, ver, prev, updatable, latest, extra)
    local t = {
      emulator = id, name = name, current = cur, current_version = ver, previous = prev, updatable = updatable, latest = latest,
      auto_update = false, builtin = builtin(ver), installed = {}, builds_from_source = false,
    }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
  end
  return {
    e("retroarch", "RetroArch", "builtin", "1.22.2", nil, false, nil),
    e("drastic", "DraStic", "builtin", "2.5.2.2", nil, false, nil),
    e("melonds", "melonDS", "builtin", "1.1", nil, true, {version = "1.1", newer = false, size = 0}, {builds_from_source = true}),
    e("ppsspp", "PPSSPP", "1.20.3", "1.20.3", "builtin", true, {version = "1.20.4", newer = true, size = 48581283},
      {auto_update = true, installed = {{version = "1.20.3", upstream_version = "1.20.3"}}}),
    e("azahar", "Azahar", "builtin", "2127.0.1", nil, true, {version = "2127.1", newer = true, size = 43188852}, {builds_from_source = true}),
    e("gbads", "GBA DS", "1.6.5", "1.6.5", nil, true, {version = "1.7", newer = true, size = 7273891}),
    e("dolphin", "Dolphin", nil, nil, nil, true, {version = "2609b", newer = true, size = 0}, {builds_from_source = true}),
    e("eden", "Eden", nil, nil, nil, true, {version = "nightly-ef22d01ad2", newer = true, size = 71329721},
      {channel = "nightly", channels = {"stable", "nightly"}}),
  }
end

local function dd_state(S, name)
  local d = {
    scroll = 0, vel = 0, watts = {saver = 3.1, balanced = 4.4, performance = 5.4}, jobs = {}, busy = {}, active = "balanced",
    profiles = {
      {id = "saver", name = "Battery saver", summary = "CPU up to 1104 MHz, GPU up to 400 MHz"},
      {id = "balanced", name = "Balanced", summary = "CPU up to 1608 MHz, GPU up to 600 MHz"},
      {id = "performance", name = "Performance", summary = "CPU up to 1992 MHz, GPU up to 800 MHz"},
    },
    emu = {list = emulators(), free_bytes = 6.5 * 2 ^ 30},
  }
  if name == "duodeck-emulators" then d.scroll = 300 end
  if name == "duodeck-end" then d.scroll = 1e6 end
  if name == "duodeck-job" then
    d.scroll = 640
    d.jobs.azahar = {state = "running", phase = "build", done = 41, total = 100, started = 0, elapsed = 13 * 60}
    d.jobs.gbads = {state = "failed", error = {message = "GBA DS 1.7 has no published sha256; refusing it"}}
  end
  d.art = {
    sources = {steamgriddb = false, screenscraper = false, steam = true}, last = {steam = "ok"}, games = 14,
    has = {steamgriddbkey = false, screenscraperuser = false, screenscraperpass = false},
  }
  local keyboard = require("keyboard")
  keyboard.close()
  if name == "duodeck-artwork" or name:find("^duodeck%-keyboard") then
    d.scroll = 1e6
    d.art.sources.screenscraper, d.art.has.screenscraperuser, d.art.has.screenscraperpass = true, true, true
  end
  if name:find("^duodeck%-keyboard") then
    local secret = name == "duodeck-keyboard-secret"
    keyboard.start({title = secret and "ScreenScraper password" or "ScreenScraper user", secret = secret, hint = "Your ScreenScraper login",
                    on_done = function() end})
    keyboard.state.text = secret and "hunter22" or "retro_fan"
    if secret then keyboard.state.symbols = true end
  end
  if name == "duodeck-focus" then d.focus = "update:ppsspp"; d.scroll = 400 end
  if name == "duodeck-loading" then d.emu, d.profiles = nil, d.profiles end
  if name == "duodeck-error" then d.emu, d.emu_error = nil, "The emulator manager did not answer." end
  S.dd = d
  if name == "duodeck-end" or name == "duodeck-job" or name == "duodeck-error" or name == "duodeck-artwork" then
    d.scroll = math.min(d.scroll, require("settings").max_scroll(S))
  end
end

function M.apply(S, name)
  S.page = pages[name]
  S.now_wall = 100000
  S.clock, S.date = "12:47 PM", "Friday, 27 November"
  local discharging = (name:find("^perf") and name ~= "perf-charger") or name == "status-discharging" or name:find("^duodeck")
  S.battery = {pct = 64, status = discharging and "Discharging" or "Charging", watts = discharging and 5.4 or 3.1, out = discharging and true or nil}
  S.power_hist = {}
  for i = 1, 60 do
    S.power_hist[i] = (discharging and 5 or 3) + 1.4 * math.sin(i / 4) + (i % 11 == 0 and 1.2 or 0) + (i > 40 and 0.6 or 0)
  end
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
  if name == "perf-slow" then S.fps = {state = "live", fps = 17.1, avg = 58.4, p95 = 67.2, ring = ring(58)} end
  S.fps.shown = S.fps.fps
  if name == "perf-stall" then S.fps.shown, S.fps.wait = 0.2, 4 end
  if name == "perf-loading" then S.fps = {state = "live", ring = {}, shown = 0} end
  dd_state(S, name)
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
  S.cal = nil
  if name == "controls-calibrate" then
    S.cal = {phase = "roll", message = "Slowly roll both sticks around their edges", left = 6.4, sticks = {
      left = {at = {0.62, -0.71}, x = {-0.94, 0.88}, y = {-0.97, 0.41}},
      right = {at = {-0.2, 0.95}, x = {-0.55, 0.97}, y = {-0.9, 0.98}},
    }}
  elseif name == "controls-calibrated" then
    S.cal = {phase = "done", message = "Sticks calibrated", sticks = {
      left = {at = {0.01, -0.02}, x = {-1.04, 0.99}, y = {-1.02, 1.01}},
      right = {at = {0.0, 0.01}, x = {-0.98, 1.05}, y = {-1.06, 0.97}},
    }}
  elseif name == "controls-calibrate-failed" then
    S.cal = {phase = "failed", message = "Calibration failed", detail = "Left stick Y moved. Let go of both sticks at the start.", sticks = {
      left = {at = {0.0, 0.3}, x = {-0.01, 0.01}, y = {-0.02, 0.4}},
      right = {at = {0.0, 0.0}, x = {-0.01, 0.01}, y = {-0.01, 0.01}},
    }}
  end
  S.pads = {state = "ready", R = name == "trackpads"}
  S.touches = {}
  if name == "trackpads" then
    S.touches = {{x = 118, y = 236}, {x = 512, y = 150}}
  elseif name == "trackpads-error" then
    S.pads = {state = "error", err = "cannot open /dev/uinput"}
  end
end

return M
