-- SPDX-License-Identifier: GPL-3.0-or-later
-- Readers for the device's sysfs, procfs and Steam files.
local bit = require("bit")
local ffi = require("ffi")
local libc = require("libc")

local M = {}

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end
M.read = read

local function number(path)
  local s = read(path)
  return s and tonumber(s:match("^%s*(-?%d+%.?%d*)"))
end

local function trim(s)
  return s and (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end
M.quote = quote

-- Names in dir without "." and "..", and the set of those that are directories.
local function list(dir)
  local out, dirs = {}, {}
  local d = ffi.C.opendir(dir)
  if d == nil then return out, dirs end
  while true do
    local e = ffi.C.readdir(d)
    if e == nil then break end
    local name = ffi.string(e.name)
    if name ~= "." and name ~= ".." then
      out[#out + 1] = name
      if e.type == libc.DT_DIR then dirs[name] = true end
    end
  end
  ffi.C.closedir(d)
  return out, dirs
end
M.list = list

-- The device tree names the top panel's backlight backlight0: Steam and gamescope take the lowest name.
local BACKLIGHTS = {top = "backlight0", bottom = "backlight1"}
M.BACKLIGHTS = BACKLIGHTS

function M.scan()
  local s = {thermal = {}}
  for _, name in ipairs(list("/sys/class/power_supply")) do
    local base = "/sys/class/power_supply/" .. name
    if (read(base .. "/type") or ""):match("Battery") then s.battery = s.battery or base end
  end
  for _, name in ipairs(list("/sys/class/thermal")) do
    if name:match("^thermal_zone") then
      local base = "/sys/class/thermal/" .. name
      s.thermal[#s.thermal + 1] = {name = trim(read(base .. "/type")) or name, path = base .. "/temp"}
    end
  end
  for _, name in ipairs(list("/sys/class/devfreq")) do
    if name:match("gpu") then s.gpu = "/sys/class/devfreq/" .. name end
  end
  if s.gpu then
    for f in (read(s.gpu .. "/available_frequencies") or ""):gmatch("%d+") do
      s.gpu_max = math.max(s.gpu_max or 0, tonumber(f))
    end
  end
  s.backlight = {}
  for _, screen in ipairs({"top", "bottom"}) do
    local path = "/sys/class/backlight/" .. BACKLIGHTS[screen]
    if read(path .. "/max_brightness") then s.backlight[screen] = path end
  end
  s.cpufreq = "/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq"
  return s
end

function M.battery(s)
  if not s.battery then return nil end
  local pct = number(s.battery .. "/capacity")
  if not pct then return nil end
  -- current_avg is in µA, negative while discharging, and voltage_avg in µV. While charging, watts is the charge, not what the
  -- device uses. A full battery on a charger also reads a few mA below zero, so only the status says it is on the battery.
  local ua, uv = number(s.battery .. "/current_avg"), number(s.battery .. "/voltage_avg")
  local status = trim(read(s.battery .. "/status")) or "Unknown"
  return {
    pct = pct, status = status,
    watts = ua and uv and math.floor(math.abs(ua) * uv / 1e10 + 0.5) / 100,
    out = ua and ua < 0 and status == "Discharging" or nil,
  }
end

function M.brightness(s, screen)
  local path = s.backlight[screen]
  if not path then return nil end
  local cur, max = number(path .. "/brightness"), number(path .. "/max_brightness")
  if not cur or not max or max <= 0 then return nil end
  return {cur = cur, max = max}
end

-- Steam sets the top screen's level while it runs (steam-effects takes the request from this FIFO, which only has a
-- reader then), so its slider and saved level follow; the bottom screen, and the top one without Steam, are written
-- directly. While the screens are linked, 70-duodeck-backlight.rules copies the top screen's value to the bottom one.
local function ask_steam(level, max)
  local fifo = (os.getenv("XDG_RUNTIME_DIR") or "/run/user/1000") .. "/duodeck-steam-brightness"
  local fd = ffi.C.open(fifo, bit.bor(libc.O_WRONLY, libc.O_NONBLOCK, libc.O_CLOEXEC))
  if fd < 0 then return false end
  local line = level .. " " .. max .. "\n"
  local ok = ffi.C.write(fd, line, #line) == #line
  ffi.C.close(fd)
  return ok
end

function M.set_brightness(s, screen, value)
  local path = s.backlight[screen]
  if screen == "top" and path then
    local max = number(path .. "/max_brightness")
    if max and ask_steam(value, max) then return true end
  end
  local f = path and io.open(path .. "/brightness", "w")
  if not f then return false end
  f:write(tostring(value))
  f:close()
  return true
end

local SEPARATE = "/var/lib/duodeck/display/separate-brightness"

function M.separate_brightness()
  local f = io.open(SEPARATE)
  if f then f:close() end
  return f ~= nil
end

function M.set_separate_brightness(on)
  if not on then return os.remove(SEPARATE) ~= nil or not M.separate_brightness() end
  local f = io.open(SEPARATE, "w")
  if not f then return false end
  f:close()
  return true
end

function M.cpu()
  local cores = {}
  for line in (read("/proc/stat") or ""):gmatch("[^\n]+") do
    local n, rest = line:match("^cpu(%d+)%s+(.*)")
    if n then
      local v, total = {}, 0
      for x in rest:gmatch("%d+") do
        v[#v + 1] = tonumber(x)
        total = total + tonumber(x)
      end
      cores[tonumber(n) + 1] = {busy = total - (v[4] or 0) - (v[5] or 0), total = total}
    end
  end
  return cores
end

function M.cpu_mhz(s)
  local khz = number(s.cpufreq)
  return khz and khz / 1000
end

function M.mem()
  local t = read("/proc/meminfo") or ""
  local function kb(key) return tonumber(t:match(key .. ":%s+(%d+)")) or 0 end
  local total, avail = kb("MemTotal"), kb("MemAvailable")
  return {total = total * 1024, used = (total - avail) * 1024, swap = (kb("SwapTotal") - kb("SwapFree")) * 1024}
end

function M.temps(s)
  local out = {}
  for _, z in ipairs(s.thermal) do
    local milli = number(z.path)
    if milli then out[#out + 1] = {name = z.name, c = milli / 1000} end
  end
  return out
end

function M.gpu(s)
  if not s.gpu then return nil end
  local hz = number(s.gpu .. "/cur_freq")
  if not hz then return nil end
  return {mhz = hz / 1e6, max_mhz = (s.gpu_max or hz) / 1e6}
end

function M.wifi()
  for line in (read("/proc/net/wireless") or ""):gmatch("[^\n]+") do
    local iface, link, level = line:match("^%s*([%w_.-]+):%s+%d+%s+(-?[%d.]+)%s+(-?[%d.]+)")
    if iface then
      level = tonumber(level)
      if level and level > 0 then level = level - 256 end
      return {iface = iface, link = tonumber(link), dbm = level}
    end
  end
  return nil
end

-- `nmcli -t -f ACTIVE,SSID dev wifi` marks the active network "yes:<ssid>" and escapes ":" and "\\" with a backslash;
-- `iwctl station <interface> show` prints "Connected network".
function M.parse_ssid(text)
  text = text:gsub("\27%[[%d;]*m", "")
  local active = text:match("^yes:([^\n]*)") or text:match("\nyes:([^\n]*)")
  if active then return trim((active:gsub("\\(.)", "%1"))) end
  return trim(text:match("Connected network%s+([^\n]-)%s*\n"))
end

-- `pactl get-sink-volume` prints "Volume: front-left: 29491 /  45% / ...", `pactl get-sink-mute` "Mute: no".
function M.parse_volume(text)
  local v = text:match("Volume:[^\n]-(%d+)%%")
  if not v then return nil end
  return {pct = tonumber(v), muted = text:find("Mute: yes", 1, true) ~= nil}
end

-- gamescope stores the focused app and the apps it can focus as CARDINAL arrays on the first X server's root.
function M.parse_cardinals(line)
  local values = line:match("= (.*)$")
  local out = {}
  for n in (values or ""):gmatch("%d+") do out[#out + 1] = tonumber(n) end
  return out
end

function M.steam_root()
  return (os.getenv("HOME") or "") .. "/.local/share/Steam"
end

local config_paths
local function config_heads(root)
  if not config_paths or #config_paths == 0 then
    config_paths = {}
    for _, id in ipairs(list(root .. "/userdata")) do
      config_paths[#config_paths + 1] = root .. "/userdata/" .. id .. "/config/localconfig.vdf"
    end
  end
  local heads = {}
  for _, path in ipairs(config_paths) do
    local f = io.open(path, "r")
    if f then
      heads[#heads + 1] = f:read(32768) or ""
      f:close()
    end
  end
  return heads
end

-- Steam stores "Enable UI sounds" (enable_ui_sounds) as System\EnableUISounds in localconfig.vdf only once it has been
-- changed; it is on by default.
function M.ui_sounds(root)
  for _, head in ipairs(config_heads(root)) do
    if head:match('"EnableUISounds"%s+"0"') then return false end
  end
  return true
end

-- Steam shows 12-hour time unless the friends setting use24hour_clock (protobuf field 21, stored hex in localconfig.vdf) is on.
function M.clock_24h(root)
  for _, head in ipairs(config_heads(root)) do
    local hex = head:match('"settings"%s+"(%x+)"')
    if hex then
      local pos, n = 1, math.floor(#hex / 2)
      local function byte()
        local b = tonumber(hex:sub(pos * 2 - 1, pos * 2), 16)
        pos = pos + 1
        return b
      end
      local function varint()
        local v, shift = 0, 0
        while pos <= n do
          local b = byte()
          v = v + bit.band(b, 127) * 2 ^ shift
          shift = shift + 7
          if b < 128 then return v end
        end
      end
      while pos <= n do
        local key = varint()
        if not key then break end
        local field, wire = math.floor(key / 8), key % 8
        if wire == 0 then
          local v = varint()
          if field == 21 then return v == 1 end
        elseif wire == 2 then
          pos = pos + (varint() or n)
        elseif wire == 1 then
          pos = pos + 8
        elseif wire == 5 then
          pos = pos + 4
        else
          break
        end
      end
    end
  end
  return false
end

function M.libraries(root)
  local libs, seen = {root}, {[root] = true}
  for path in (read(root .. "/steamapps/libraryfolders.vdf") or ""):gmatch('"path"%s+"([^"]+)"') do
    if not seen[path] then
      seen[path] = true
      libs[#libs + 1] = path
    end
  end
  return libs
end

local function acf(text, key)
  return text:match('"' .. key .. '"%s+"(.-)"')
end

function M.app_name(root, appid)
  for _, lib in ipairs(M.libraries(root)) do
    local text = read(lib .. "/steamapps/appmanifest_" .. appid .. ".acf")
    local name = text and acf(text, "name")
    if name then return name end
  end
  return nil
end

-- Steam puts SteamAppId in the environment of a game's processes; the oldest of them started when the launch began.
-- 100 is the kernel's clock tick rate (CLK_TCK).
function M.game_started_at(appid)
  local uptime = tonumber((read("/proc/uptime") or ""):match("^([%d.]+)"))
  if not uptime then return nil end
  local oldest
  local want = "SteamAppId=" .. tonumber(appid) .. "\0"
  for _, pid in ipairs(list("/proc")) do
    local env = pid:match("^%d+$") and read("/proc/" .. pid .. "/environ")
    if env and (env:sub(1, #want) == want or env:find("\0" .. want, 1, true)) then
      -- starttime is field 22 of stat; the process name in field 2 may hold spaces, so count from the closing bracket
      local rest = (read("/proc/" .. pid .. "/stat") or ""):match("%) (.*)$") or ""
      local ticks, n = nil, 0
      for field in rest:gmatch("%S+") do
        n = n + 1
        if n == 20 then
          ticks = tonumber(field)
          break
        end
      end
      if ticks and (not oldest or ticks < oldest) then oldest = ticks end
    end
  end
  return oldest and os.time() - math.max(0, uptime - oldest / 100) or nil
end

local ART = {"library_hero.jpg", "library_header.jpg", "header.jpg", "library_capsule.jpg", "library_600x900.jpg"}

-- Steam keeps library art in appcache/librarycache/<appid>/, in newer clients inside one more folder per image.
function M.find_art(root, appid)
  local base = root .. "/appcache/librarycache/" .. appid
  local found = {}
  local names, dirs = list(base)
  for _, name in ipairs(names) do
    if dirs[name] then
      local inner, inner_dirs = list(base .. "/" .. name)
      for _, file in ipairs(inner) do
        if not inner_dirs[file] then found[file] = found[file] or (base .. "/" .. name .. "/" .. file) end
      end
    else
      found[name] = found[name] or (base .. "/" .. name)
    end
  end
  for _, name in ipairs(ART) do
    if found[name] then return found[name] end
  end
  return nil
end

-- Steam keeps a running download's progress in its app manifest (StateFlags bits: 2 update required,
-- 256 update running, 512 paused, 1024 update started).
local function manifest_download(path, id)
  local text = read(path)
  if not text then return nil end
  local flags = tonumber(acf(text, "StateFlags")) or 0
  local total, done = tonumber(acf(text, "BytesToDownload")) or 0, tonumber(acf(text, "BytesDownloaded")) or 0
  local running, paused = bit.band(flags, 256) ~= 0, bit.band(flags, 512) ~= 0
  local started = bit.band(flags, 1024) ~= 0
  if total > 0 and (running or paused or started or (bit.band(flags, 2) ~= 0 and done > 0)) then
    return {
      id = id, name = acf(text, "name") or ("App " .. id), total = total, done = done,
      state = paused and "Paused" or (running and "Downloading" or "Waiting"),
    }
  end
end

-- Every manifest is read only when full is set; otherwise only those of apps with a steamapps/downloading/<appid>
-- folder (Steam keeps one while a download or update runs or is paused) and those listed in known.
function M.downloads(root, full, known)
  local out, seen = {}, {}
  for _, lib in ipairs(M.libraries(root)) do
    local apps = lib .. "/steamapps"
    local ids = {}
    if full then
      for _, file in ipairs(list(apps)) do
        local id = file:match("^appmanifest_(%d+)%.acf$")
        if id then ids[#ids + 1] = tonumber(id) end
      end
    else
      for _, name in ipairs(list(apps .. "/downloading")) do
        if name:match("^%d+$") then ids[#ids + 1] = tonumber(name) end
      end
      for id in pairs(known or {}) do ids[#ids + 1] = id end
    end
    for _, id in ipairs(ids) do
      local d = not seen[id] and manifest_download(apps .. "/appmanifest_" .. id .. ".acf", id)
      if d then
        seen[id] = true
        out[#out + 1] = d
      end
    end
  end
  return out
end

-- duodeck-emulators --background writes one JSON file per job; a running job's pid is checked, as the CLI does.
function M.emulator_jobs(json)
  local dir = (os.getenv("HOME") or "") .. "/.local/share/duodeck/emulators/jobs"
  local out = {}
  for _, name in ipairs(list(dir)) do
    local j = name:match("%.json$") and json.decode(read(dir .. "/" .. name) or "")
    if type(j) == "table" and j.state == "running" and tonumber(j.pid) and ffi.C.kill(tonumber(j.pid), 0) == 0 then
      local argv = type(j.argv) == "table" and j.argv or {}
      if argv[1] == "install" and argv[2] then
        out[#out + 1] = {emulator = argv[2], phase = j.phase, done = tonumber(j.done) or 0, total = tonumber(j.total) or 0}
      end
    end
  end
  return out
end

local PROFILES = "/usr/share/duodeck/power-profiles"
local POWER_RUN = "/run/duodeck-power"

function M.power_profiles()
  local out = {}
  for line in (read(PROFILES) or ""):gmatch("[^\n]+") do
    if line:sub(1, 1) ~= "#" then
      local id, name, cpu, gpu, summary = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)")
      if id then out[#out + 1] = {id = id, name = name, cpu_khz = tonumber(cpu), gpu_hz = tonumber(gpu), summary = summary} end
    end
  end
  return out
end

function M.power_active()
  return trim(read(POWER_RUN .. "/active"))
end

function M.power_request(id)
  local f = io.open(POWER_RUN .. "/request", "w")
  if not f then return false end
  f:write(id, "\n")
  f:close()
  return true
end

function M.overlay_path()
  local dir = os.getenv("XDG_RUNTIME_DIR")
  return dir and (dir .. "/mangohud.conf")
end

-- Steam writes "no_display" when the performance overlay is off and "preset=N" for level N.
function M.overlay()
  local path = M.overlay_path()
  local text = path and read(path)
  if not text then return {available = false} end
  return {available = true, shown = not text:find("no_display", 1, true)}
end

function M.toggle_overlay()
  local path = M.overlay_path()
  local text = path and read(path)
  if not text then return false end
  local new
  if text:find("no_display", 1, true) then
    new = text:gsub("no_display", "preset=1", 1)
  else
    new = text:gsub("preset=%d+", "no_display", 1)
  end
  if new == text then return false end
  local f = io.open(path, "w")
  if not f then return false end
  f:write(new)
  f:close()
  return true
end

return M
