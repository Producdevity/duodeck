-- SPDX-License-Identifier: GPL-3.0-or-later
-- Readers for the device's sysfs, procfs and Steam files. Everything here is a plain read; nothing blocks for long.
local bit = require("bit")
local proc = require("proc")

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

local function list(dir)
  local out = {}
  for line in proc.run("ls -1 " .. quote(dir)):gmatch("[^\n]+") do out[#out + 1] = line end
  return out
end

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
  for _, name in ipairs(list("/sys/class/backlight")) do
    if not s.backlight or name == "backlight0" then s.backlight = "/sys/class/backlight/" .. name end
  end
  s.cpufreq = "/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq"
  return s
end

function M.battery(s)
  if not s.battery then return nil end
  local pct = number(s.battery .. "/capacity")
  if not pct then return nil end
  -- current_avg is in µA, negative while discharging, and voltage_avg in µV. The sign says which way the energy goes;
  -- watts is its size. While charging it is the charge, not what the device uses.
  local ua, uv = number(s.battery .. "/current_avg"), number(s.battery .. "/voltage_avg")
  return {
    pct = pct, status = trim(read(s.battery .. "/status")) or "Unknown",
    watts = ua and uv and math.floor(math.abs(ua) * uv / 1e10 + 0.5) / 100,
    out = ua and ua < 0 or nil,
  }
end

function M.brightness(s)
  if not s.backlight then return nil end
  local cur, max = number(s.backlight .. "/brightness"), number(s.backlight .. "/max_brightness")
  if not cur or not max or max <= 0 then return nil end
  return {cur = cur, max = max}
end

-- The second panel follows backlight0 (70-duodeck-backlight.rules), so only the main one is written.
function M.set_brightness(s, value)
  local f = io.open(s.backlight .. "/brightness", "w")
  if not f then return false end
  f:write(tostring(value))
  f:close()
  return true
end

-- Cumulative busy and total jiffies per core; the caller takes differences.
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

-- Reads `nmcli -t -f ACTIVE,SSID dev wifi` (the active network is the "yes:<ssid>" line, ":" and "\\" escaped
-- with a backslash) or, without NetworkManager, `iwctl station <interface> show`, which prints "Connected network".
function M.parse_ssid(text)
  text = text:gsub("\27%[[%d;]*m", "")
  local active = text:match("^yes:([^\n]*)") or text:match("\nyes:([^\n]*)")
  if active then return trim((active:gsub("\\(.)", "%1"))) end
  return trim(text:match("Connected network%s+([^\n]-)%s*\n"))
end

-- Reads `pactl get-sink-volume` and `pactl get-sink-mute` ("Volume: front-left: 29491 /  45% / ...", "Mute: no").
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

-- The start of each account's localconfig.vdf, where the settings read here are.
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

-- Steam's "Enable UI sounds" (client setting enable_ui_sounds) is stored as System\EnableUISounds in localconfig.vdf
-- only once it has been changed; it is on by default.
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

-- Steam puts SteamAppId in the environment of a game's processes. The oldest of them started when the launch began.
-- Returns the wall-clock time of that start, or nil. 100 is the kernel's clock tick rate (CLK_TCK) on Linux.
function M.game_since(appid)
  local uptime = tonumber((read("/proc/uptime") or ""):match("^([%d.]+)"))
  if not uptime then return nil end
  local oldest
  local files = proc.run("grep -azl '^SteamAppId=" .. tonumber(appid) .. "$' /proc/[0-9]*/environ 2>/dev/null")
  for pid in files:gmatch("/proc/(%d+)/environ") do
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
  return oldest and os.time() - math.max(0, uptime - oldest / 100) or nil
end

local ART = {"library_hero.jpg", "library_header.jpg", "header.jpg", "library_capsule.jpg", "library_600x900.jpg"}

-- Steam keeps library art in appcache/librarycache/<appid>/, in newer clients inside one more folder per image.
-- Older clients wrote <appid>_<name> files next to it.
function M.find_art(root, appid)
  local dir = root .. "/appcache/librarycache"
  local found = {}
  for path in proc.run("find " .. quote(dir .. "/" .. appid) .. " -maxdepth 2 -type f"):gmatch("[^\n]+") do
    local name = path:match("[^/]+$")
    found[name] = found[name] or path
  end
  for _, name in ipairs(ART) do
    if found[name] then return found[name] end
    local legacy = dir .. "/" .. appid .. "_" .. name
    local f = io.open(legacy, "r")
    if f then
      f:close()
      return legacy
    end
  end
  return nil
end

-- Steam keeps a running download's progress in its app manifest (StateFlags bits: 2 update required,
-- 256 update running, 512 paused, 1024 update started).
function M.downloads(root)
  local out = {}
  for _, lib in ipairs(M.libraries(root)) do
    for _, file in ipairs(list(lib .. "/steamapps")) do
      local id = file:match("^appmanifest_(%d+)%.acf$")
      local text = id and read(lib .. "/steamapps/" .. file)
      if text then
        local flags = tonumber(acf(text, "StateFlags")) or 0
        local total, done = tonumber(acf(text, "BytesToDownload")) or 0, tonumber(acf(text, "BytesDownloaded")) or 0
        local running, paused = bit.band(flags, 256) ~= 0, bit.band(flags, 512) ~= 0
        local started = bit.band(flags, 1024) ~= 0
        if total > 0 and (running or paused or started or (bit.band(flags, 2) ~= 0 and done > 0)) then
          out[#out + 1] = {
            id = tonumber(id), name = acf(text, "name") or ("App " .. id), total = total, done = done,
            state = paused and "Paused" or (running and "Downloading" or "Waiting"),
          }
        end
      end
    end
  end
  return out
end

-- Power profiles (duodeck-power): /usr/share/duodeck/power-profiles lists "id|name|cpu kHz|gpu Hz|summary|fps".
local PROFILES = "/usr/share/duodeck/power-profiles"
local POWER_RUN = "/run/duodeck-power"

function M.power_profiles()
  local out = {}
  for line in (read(PROFILES) or ""):gmatch("[^\n]+") do
    if line:sub(1, 1) ~= "#" then
      local id, name, cpu, gpu, summary, fps = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|?([^|]*)$")
      if id then out[#out + 1] = {id = id, name = name, cpu_khz = tonumber(cpu), gpu_hz = tonumber(gpu), summary = summary, fps = tonumber(fps)} end
    end
  end
  return out
end

-- The profile duodeck-power applied last; nil before it has run.
function M.power_active()
  return trim(read(POWER_RUN .. "/active"))
end

-- Asks duodeck-power.path to apply a profile; the request is a file only root acts on.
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
