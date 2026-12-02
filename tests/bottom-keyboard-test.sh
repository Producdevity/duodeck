#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The bottom screen's touch keyboard: typing, layers, backspace, Save and Cancel, without LÖVE.
root=$(cd "$(dirname "$0")/.." && pwd)
lua=$(command -v luajit || command -v lua) || { echo "skip  bottom-keyboard: no lua here"; exit 0; }
exec "$lua" - "$root/rootfs/overlay/usr/share/duodeck/bottom-screen" <<'LUA'
package.path = arg[1] .. "/?.lua;" .. package.path
local now = 0
love = {graphics = {}, timer = {getTime = function() return now end}}
-- LÖVE ships the utf8 library; plain LuaJIT does not.
package.preload.utf8 = function()
  return {offset = function(s, n)
    if n ~= -1 or #s == 0 then return nil end
    local i = #s
    while i > 1 and s:byte(i) >= 128 and s:byte(i) < 192 do i = i - 1 end
    return i
  end}
end
package.loaded.ui = {color = {}, inside = function(b, x, y) return x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h end}
local K = require("keyboard")
local fails = 0
local function eq(got, want, what)
  if got ~= want then fails = fails + 1; print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want))) end
end
local function find(id)
  for _, b in ipairs(K.keys()) do if b.id == id then return b end end
end
local function tap(id, touch)
  local b = assert(find(id), id)
  K.press(touch or 1, b.x + b.w / 2, b.y + b.h / 2)
  return K.release(touch or 1)
end

local saved
K.start({title = "t", on_done = function(text) saved = text end})
tap("ch:q"); tap("shift"); tap("ch:W"); tap("ch:e"); tap("layer"); tap("ch:!"); tap("layer")
eq(K.state.text, "qWe!", "letters, one-shot shift, symbols")
tap("back")
eq(K.state.text, "qWe", "delete")
K.textinput("rty")
eq(K.state.text, "qWerty", "physical keyboard types into the line")
K.textinput("\n")
eq(K.state.text, "qWerty", "control characters are ignored")

local b = find("back")
K.press(1, b.x + 2, b.y + 2)
now = 0.3; eq(K.tick(now), false, "no repeat before the delay")
now = 0.5; eq(K.tick(now), true, "repeats after the delay")
eq(K.state.text, "qWert", "repeat deleted one")
K.release(1)
eq(K.state.text, "qWert", "releasing after a repeat deletes nothing more")
eq(K.animating(), false, "no animation once released")

local c = find("ch:a")
K.press(1, c.x + 2, c.y + 2)
K.move(1, c.x + 2, c.y - 200)
eq(K.release(1), nil, "sliding off a key does not type it")
eq(K.state.text, "qWert", "text unchanged")

tap("done")
eq(saved, "qWert", "Save hands the text over")
eq(K.open, false, "and closes")

saved = nil
K.start({title = "t", on_done = function(text) saved = text end})
tap("ch:a")
K.press(1, 20, 20)
K.release(1)
eq(saved, nil, "Cancel hands nothing over")
eq(K.open, false, "and closes")

K.start({title = "t", on_done = function(text) saved = text end})
K.textinput("abc"); K.key("backspace"); K.key("return")
eq(saved, "ab", "Return saves")
if fails > 0 then os.exit(1) end
print("bottom keyboard: ok")
LUA
