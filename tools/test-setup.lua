-- Tests the parsers of the first-start screen (rootfs/overlay/usr/share/duodeck/setup) without LÖVE.
--   lua tools/test-setup.lua [steam manifest]
package.path = "rootfs/overlay/usr/share/duodeck/setup/?.lua;" .. package.path
local net = require("net")
local fails = 0
local function eq(got, want, what)
  if got ~= want then
    fails = fails + 1
    print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
  end
end

local list = net.parse_scan("*:Home\\:Net:80:WPA2\n :Cafe:40:\n :Home\\:Net:60:WPA2\n :::\n :Open:90:--\nrc=0\n")
eq(#list, 3, "networks")
eq(list[1].ssid, "Home:Net", "connected first, colon unescaped")
eq(list[1].active, true, "active")
eq(list[2].ssid, "Open", "then by signal")
eq(list[2].secure, false, "-- is open")
eq(list[3].secure, false, "empty security is open")
eq(net.scan_failed("rc=0\n"), false, "scan ok")
eq(net.scan_failed("Error: NetworkManager is not running.\nrc=8\n"), true, "scan failed")

eq(net.quote("it's"), "'it'\\''s'", "quote")
eq(net.connect_cmd("a b", "p'w"), "nmcli --wait 45 device wifi connect 'a b' password 'p'\\''w' 2>&1; echo rc=$?", "connect")
eq(net.connect_cmd("x", "", true), "nmcli --wait 45 device wifi connect 'x' hidden yes 2>&1; echo rc=$?", "hidden")
eq(net.connect_error("Device 'wlan0' successfully activated.\nrc=0\n"), nil, "connected")
eq(net.connect_error("Error: Connection activation failed: Secrets were required, but not provided.\nrc=4\n"),
  "Wrong password, or the network did not accept it.", "wrong password")
eq(net.connect_error("Error: No network with SSID 'x' found.\nrc=10\n"),
  "That network is out of range or its name is spelled differently.", "no ssid")
eq(net.online("rc=0\n"), true, "online")
eq(net.online("rc=22\n"), true, "http error is online")
eq(net.online("rc=6\n"), false, "no dns")

local kb = require("keyboard")
local k = kb.new()
eq(k:focused().label, "q", "starts on q")
k:move("up")
eq(k:focused().label, "1", "up to digits")
k:move("up")
eq(k.on_top, true, "up from digits leaves the keyboard")
k:move("down")
eq(k.on_top, false, "back on the digits")
for _ = 1, 4 do k:move("down") end
eq(k:focused().id, "sym", "down the left edge to #+=")
k:move("right")
eq(k:focused().id, "space", "then space")
eq(k:move("down"), "bottom", "down from the last row")
local seen = {}
for _, layer in ipairs({"abc", "ABC", "sym"}) do
  for _, row in ipairs(kb.rows(layer)) do
    for _, key in ipairs(row) do if key.char then seen[key.char] = true end end
  end
end
for c = 32, 126 do
  if not seen[string.char(c)] then eq(string.char(c), nil, "printable character reachable") end
end

if arg[1] then
  local parts, total = net.parse_manifest(io.open(arg[1]):read("a"))
  print(("manifest: %d parts, %d bytes"):format(#parts, total))
  eq(#parts > 0, true, "manifest parts")
end
print(fails == 0 and "ok" or (fails .. " failed"))
os.exit(fails == 0 and 0 or 1)
