-- SPDX-License-Identifier: GPL-3.0-or-later
-- Invented readings for the screenshots (DUODECK_BOTTOM_SHOT). Nothing here is read from a device.
local M = {}

M.names = {
  "home", "home-downloads", "home-playing", "home-playing-download", "home-playing-noart", "home-charging", "perf", "perf-stall", "perf-loading",
  "perf-slow", "perf-charger", "perf-overlay", "perf-nodata", "perf-idle", "controls", "controls-separate", "controls-muted", "controls-calibrate",
  "controls-calibrated", "controls-calibrate-failed", "controls-sticks", "controls-sticks-uncalibrated", "trackpads", "trackpads-error", "duodeck", "duodeck-update-down", "duodeck-update-staged",
  "duodeck-update-rolledback", "duodeck-update-uptodate", "duodeck-emulators", "duodeck-job",
  "duodeck-end", "duodeck-components", "duodeck-focus", "duodeck-loading", "duodeck-error", "duodeck-artwork", "duodeck-art-unknown", "duodeck-keyboard", "duodeck-keyboard-secret",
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

local pages = {}
for _, n in ipairs(M.names) do
  local prefix = n:match("^[^-]+")
  pages[n] = ({home = 1, perf = 2, controls = 3, trackpads = 4, duodeck = 5})[prefix]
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

-- `duodeck-components --json overview`, trimmed the same way.
local function components()
  local function b(kind, version, title, t)
    t = t or {}
    t.kind, t.version, t.name = kind, version, title
    return t
  end
  local function k(kind, title, have, more, updates)
    local builds = {b(kind, "stock", "Stock", {stock = true, builtin = true})}
    for _, x in ipairs(have) do builds[#builds + 1] = x end
    local installed = {unpack(builds)}
    for _, x in ipairs(more) do builds[#builds + 1] = x end
    return {kind = kind, name = title, installed = installed, builds = builds, updates = updates or {}, auto_update = kind == "fex"}
  end
  return {
    k("dxvk", "Direct3D 8-11", {b("dxvk", "sarek-1.14.1-arm64ec", "DXVK-Sarek 1.14.1 (ARM64EC)", {builtin = true})},
      {b("dxvk", "sarek-1.14.1", "DXVK-Sarek 1.14.1", {size = 9e6, verdict = {result = "works"}}),
       b("dxvk", "sarek-async-1.12.0", "DXVK-Sarek async 1.12.0", {size = 9e6, verdict = {result = "works"}})}),
    k("fex", "x86 emulation (FEX)", {b("fex", "fex-2611.1", "FEX 2611.1", {removable = true, size = 11e6})},
      {b("fex", "fex-2612", "FEX 2612", {size = 3e6}), b("fex", "fex-duodeck-2612-4", "FEX (DuoDeck) 2612-4", {size = 3e6})},
      {"fex-2612"}),
    k("mesa", "GPU driver (Mesa)", {}, {b("mesa", "mesa-duodeck-26.3.2", "Mesa (DuoDeck) 26.3.2", {size = 12e6})}),
    k("proton", "Proton", {b("proton", "duodeck-proton", "Proton 11.0-3 (DuoDeck)", {builtin = true})},
      {b("proton", "ge-11-17", "GE-Proton 11-17", {size = 650 * 2 ^ 20})}),
  }
end

local function dd_state(S, name)
  local d = {
    scroll = 0, vel = 0, jobs = {}, busy = {},
    emu = {list = emulators(), free_bytes = 6.5 * 2 ^ 30},
    comp = {kinds = components(), restart = name == "duodeck-components"}, comp_open = {}, comp_jobs = {},
    upd = {state = "available", current = "0.2.0", channel = "stable",
           latest = {version = "0.3.0", prerelease = false, size = 1.31 * 2 ^ 30}},
  }
  local u = d.upd
  if name == "duodeck-update-down" then u.state, u.done, u.total = "downloading", 0.62 * 2 ^ 30, 1.31 * 2 ^ 30 end
  if name == "duodeck-update-staged" then u.state = "staged" end
  if name == "duodeck-update-rolledback" then u.state, u.result, u.latest = "uptodate", "rolledback 0.3.0", nil end
  if name == "duodeck-update-uptodate" then
    u.state, u.channel, u.current, u.result = "uptodate", "prerelease", "0.3.0-beta.2", "installed 0.3.0-beta.2"
    u.latest = {version = "0.3.0-beta.2", prerelease = true}
  end
  if name == "duodeck-emulators" then d.scroll = 540 end
  if name == "duodeck-end" then d.scroll = 1e6 end
  if name == "duodeck-components" then
    d.comp_open = {dxvk = true, fex = true}
    d.comp_jobs["dxvk/sarek-1.14.1"] = {state = "running", phase = "download", done = 41, total = 100}
    d.scroll = 1240
  end
  if name == "duodeck-job" then
    d.scroll = 880
    d.jobs.azahar = {state = "running", phase = "build", done = 41, total = 100, started = 0, elapsed = 13 * 60}
    d.jobs.gbads = {state = "failed", error = {message = "GBA DS 1.7 has no published sha256; refusing it"}}
  end
  d.art = {
    sources = {steamgriddb = false, screenscraper = false, steam = true}, last = {steam = "ok"}, games = 14,
    has = {steamgriddbkey = false, screenscraperuser = false, screenscraperpass = false},
  }
  local keyboard = require("keyboard")
  keyboard.close()
  if name == "duodeck-art-unknown" then d.art = nil end
  if name == "duodeck-artwork" or name == "duodeck-art-unknown" or name:find("^duodeck%-keyboard") then
    d.scroll = 1e6
    if d.art then d.art.sources.screenscraper, d.art.has.screenscraperuser, d.art.has.screenscraperpass = true, true, true end
  end
  if name:find("^duodeck%-keyboard") then
    local secret = name == "duodeck-keyboard-secret"
    keyboard.start({title = secret and "ScreenScraper password" or "ScreenScraper user", secret = secret, hint = "Your ScreenScraper login",
                    on_done = function() end})
    keyboard.state.text = secret and "hunter22" or "retro_fan"
    if secret then keyboard.state.symbols = true end
  end
  if name == "duodeck-focus" then d.focus = "update:ppsspp"; d.scroll = 640 end
  if name == "duodeck-loading" then d.emu = nil end
  if name == "duodeck-error" then d.emu, d.emu_error = nil, "The emulator manager did not answer." end
  S.dd = d
  if name == "duodeck-end" or name == "duodeck-job" or name == "duodeck-error" or name == "duodeck-artwork" or name == "duodeck-art-unknown" then
    d.scroll = math.min(d.scroll, require("settings").max_scroll(S))
  end
end

function M.apply(S, name)
  require("pages").can_calibrate = true
  S.page = pages[name]
  S.now_wall = 100000
  S.clock, S.date = "12:47 PM", "Friday, 27 November"
  local charging = name == "home-charging" or name == "perf-charger" or name == "home" or name == "home-downloads"
  S.battery = {pct = 64, status = charging and "Charging" or "Discharging", watts = charging and 3.1 or 5.4, out = not charging or nil}
  S.wifi = {iface = "wlan0", dbm = -58, ssid = "Home network"}
  S.volume = {pct = 45, muted = name == "controls-muted"}
  S.separate = name == "controls-separate"
  S.bright = {top = {cur = 140, max = 255}, bottom = {cur = S.separate and 90 or 140, max = 255}}
  S.power = {
    active = "balanced",
    profiles = {
      {id = "saver", name = "Battery saver", cpu_khz = 1104000, gpu_hz = 400000000},
      {id = "balanced", name = "Balanced", cpu_khz = 1608000, gpu_hz = 800000000},
      {id = "performance", name = "Performance", cpu_khz = 1992000, gpu_hz = 800000000},
    },
  }
  S.play = nil
  if name:find("playing") or (name:find("^perf") and name ~= "perf-idle") then
    S.play = {appid = 2379780, name = "Balatro", since = S.now_wall - 47 * 60, art = name ~= "home-playing-noart" and art() or nil}
  end
  S.cpu = {38, 61, 22, 74}
  S.cpu_mhz = 1416
  S.gpu = {mhz = 600, max_mhz = 800}
  S.gpu_load = 57
  S.mem = {total = 2.9 * 2 ^ 30, used = 1.7 * 2 ^ 30, swap = 0}
  S.temps = {{name = "soc-thermal", c = 61.2}, {name = "gpu-thermal", c = 58.9}}
  if name == "perf-nodata" then S.gpu, S.gpu_load, S.temps = nil, nil, {} end
  S.overlay = {available = name ~= "perf-nodata", shown = name == "perf-overlay"}
  S.fps = {state = "live", fps = 29.8, avg = 33.6, low = 24.1, p95 = 41.2, ring = ring()}
  if name == "perf-slow" then S.fps = {state = "live", fps = 17.1, avg = 58.4, low = 12.3, p95 = 67.2, ring = ring(58)} end
  S.fps.shown = S.fps.fps
  if name == "perf-stall" then S.fps.shown, S.fps.wait = 0.2, 4 end
  if name == "perf-loading" then S.fps = {state = "live", ring = {}} end
  if name == "perf-nodata" then S.fps = {state = "nodata", ring = {}} end
  dd_state(S, name)
  S.downloads = {}
  if name == "home-downloads" then
    S.downloads = {
      {id = 1, name = "Hades", total = 14.1 * 2 ^ 30, done = 9.2 * 2 ^ 30, state = "Downloading", rate = 5.4 * 2 ^ 20},
      {id = 2, name = "Celeste", total = 1.2 * 2 ^ 30, done = 0.1 * 2 ^ 30, state = "Waiting"},
      {name = "Azahar", total = 100, done = 41, state = "Building"},
    }
  elseif name == "home-playing-download" then
    S.downloads = {{id = 1, name = "Hades", total = 14.1 * 2 ^ 30, done = 9.2 * 2 ^ 30, state = "Downloading", rate = 5.4 * 2 ^ 20}}
  end
  S.toast = name == "controls" and {text = "Saved duodeck-1764276420.png"} or nil
  S.pressed = name == "controls-muted" and "mute" or (name == "perf-charger" and "profile:saver" or nil)
  S.cal = nil
  S.hold_failure = nil
  -- A stick's farthest radius per edge sector, from a function of the sector's angle (0 = right, pi / 2 = down).
  local function stick(x, y, f)
    local reach = {}
    for i = 1, 32 do reach[i] = f((i - 1) * 2 * math.pi / 32) end
    return {at = {x, y}, reach = reach}
  end
  local function upto(a1, a2, r) return function(a) return (a >= a1 and a <= a2) and r or 0.05 end end
  if name == "controls-calibrate" then
    S.cal = {phase = "roll", message = "Slowly roll both sticks around their edges", left = 6.4, sticks = {
      left = stick(0.62, -0.71, upto(0, 5.2, 0.97)),
      right = stick(-0.2, 0.95, upto(0, 2.1, 0.99)),
    }}
  elseif name == "controls-calibrated" then
    S.cal = {phase = "test", message = "Sticks calibrated", sticks = {
      left = stick(0.01, -0.02, function() return 0.02 end),
      right = stick(0.0, 0.01, function() return 0.01 end),
    }}
  elseif name == "controls-sticks" then
    S.cal = {phase = "test", message = "Sticks calibrated", sticks = {
      left = stick(0.71, -0.70, function() return 1 end),
      right = stick(-0.03, 0.02, upto(0.3, 3.6, 1)),
    }}
  elseif name == "controls-sticks-uncalibrated" then
    S.hold_failure = "Not authorized"
    S.cal = {phase = "test", message = "Sticks not calibrated", sticks = {
      left = stick(-0.1, 0.06, function(a) return 0.1 + 0.05 * math.cos(a) end),
      right = stick(0.17, 0.11, function(a) return 0.15 end),
    }}
  elseif name == "controls-calibrate-failed" then
    S.cal = {phase = "test", message = "Calibration failed", detail = "Left stick Y moved. Let go of both sticks at the start.", sticks = {
      left = stick(0.0, 0.3, function(a) return (a > 1 and a < 2) and 0.4 or 0.01 end),
      right = stick(0.0, 0.0, function() return 0.01 end),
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
