-- SPDX-License-Identifier: GPL-3.0-or-later
-- Commands for nmcli and Valve's CDN, and parsers for their output. Plain Lua, no LÖVE: tools/test-setup.lua runs it.
local M = {}

function M.quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Any answer from the CDN, even an HTTP error (curl exit 22), means the Internet is reachable.
M.online_cmd = "curl -fsI --max-time 8 https://client-update.steamstatic.com/ -o /dev/null; echo rc=$?"

function M.online(out)
  local rc = out and out:match("rc=(%d+)")
  return rc == "0" or rc == "22"
end

M.scan_cmd = "nmcli radio wifi on 2>/dev/null; "
  .. "nmcli -t -e yes -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan yes 2>&1; echo rc=$?"

-- Splits one line of `nmcli -t -e yes` output on the colons it did not escape.
local function fields(line)
  local out, cur, i = {}, {}, 1
  while i <= #line do
    local c = line:sub(i, i)
    if c == "\\" and i < #line then
      cur[#cur + 1] = line:sub(i + 1, i + 1)
      i = i + 2
    elseif c == ":" then
      out[#out + 1] = table.concat(cur)
      cur = {}
      i = i + 1
    else
      cur[#cur + 1] = c
      i = i + 1
    end
  end
  out[#out + 1] = table.concat(cur)
  return out
end

-- Networks with a name, strongest first and the connected one on top; one row per name.
function M.parse_scan(out)
  local by_name, list = {}, {}
  for line in (out or ""):gmatch("[^\n]+") do
    if not line:match("^rc=") then
      local f = fields(line)
      local ssid, signal = f[2], tonumber(f[3])
      if ssid and ssid ~= "" and signal then
        local sec = f[4] or ""
        local net = {ssid = ssid, signal = signal, secure = sec ~= "" and sec ~= "--", active = f[1] == "*"}
        local old = by_name[ssid]
        if not old then
          by_name[ssid] = net
          list[#list + 1] = net
        else
          old.active = old.active or net.active
          if net.signal > old.signal then old.signal, old.secure = net.signal, net.secure end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    if a.active ~= b.active then return a.active end
    if a.signal ~= b.signal then return a.signal > b.signal end
    return a.ssid:lower() < b.ssid:lower()
  end)
  return list
end

function M.scan_failed(out)
  local rc = (out or ""):match("rc=(%d+)%s*$")
  return rc ~= "0"
end

function M.connect_cmd(ssid, password, hidden)
  local cmd = "nmcli --wait 45 device wifi connect " .. M.quote(ssid)
  if password and password ~= "" then cmd = cmd .. " password " .. M.quote(password) end
  if hidden then cmd = cmd .. " hidden yes" end
  return cmd .. " 2>&1; echo rc=$?"
end

-- nil when connected, else a sentence for the screen.
function M.connect_error(out)
  out = out or ""
  if out:match("rc=0%s*$") then return nil end
  if out:find("Secrets were required") or out:find("802%-1X supplicant") or out:find("ssid%-not%-found") == nil
    and out:find("password") then
    return "Wrong password, or the network did not accept it."
  end
  if out:find("No network with SSID") then return "That network is out of range or its name is spelled differently." end
  if out:find("[Tt]imeout") or out:find("timed out") then return "The network did not answer in time. Try again." end
  local msg = out:match("Error: ([^\n]+)")
  return msg and ("Could not connect: " .. msg) or "Could not connect."
end

-- The parts duodeck-steam-install downloads (blocks ending in _all or _linuxarm64_linuxarm64) and their sizes, read
-- from the manifest it saved.
function M.parse_manifest(text)
  local parts, block, total = {}, nil, 0
  local cur = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local key, value = line:match('^%s*"([^"]+)"%s+"([^"]*)"')
    if key then
      cur[key] = value
    else
      local name = line:match('^\t"([^"]+)"%s*$')
      if name then
        block = name
        cur = {}
        parts[#parts + 1] = {block = block, fields = cur}
      end
    end
  end
  local out = {}
  for _, p in ipairs(parts) do
    if (p.block:match("_all$") or p.block:match("_linuxarm64_linuxarm64$")) and p.fields.file then
      local size = tonumber(p.fields.size) or 0
      out[#out + 1] = {block = p.block, file = p.fields.file, size = size}
      total = total + size
    end
  end
  return out, total
end

return M
