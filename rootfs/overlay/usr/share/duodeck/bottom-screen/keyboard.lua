-- SPDX-License-Identifier: GPL-3.0-or-later
-- A touch keyboard for one line of text, drawn over the DuoDeck page's 640x416 viewport. A key acts when the finger that
-- pressed it lifts on it; Backspace repeats while held. A physical keyboard types into the same line.
local ui = require("ui")
local lg = love.graphics
local c = ui.color

local M = {open = false}

local W, H = 640, 416
local GAP, KEY_H, TOP = 4, 52, 100

local LETTERS = {"1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm"}
local SYMBOLS = {"1234567890", "!@#$%^&*()", "-_=+[];:/", "'\"?|~\\<"}
local REPEAT_AFTER, REPEAT_EVERY = 0.45, 0.07

local utf8 = require("utf8")

local function chars(s)
  local out = {}
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = ch end
  return out
end

-- Rows of keys {id, label, x, w} in viewport coordinates.
function M.keys()
  local k = M.state
  local rows = k.symbols and SYMBOLS or LETTERS
  local out = {}
  local unit = (W - 12) / 10
  local function add(row, col, span, id, label)
    out[#out + 1] = {id = id, label = label, x = 6 + col * unit, y = TOP + (row - 1) * (KEY_H + GAP), w = span * unit - GAP, h = KEY_H}
  end
  for row = 1, 3 do
    local cs = chars(rows[row])
    local first = row == 3 and 0.5 or 0
    for i, ch in ipairs(cs) do
      local shown = (k.shift and not k.symbols) and ch:upper() or ch
      add(row, first + i - 1, 1, "ch:" .. shown, shown)
    end
  end
  add(4, 0, 1.5, "shift", k.symbols and "" or "Shift")
  local cs = chars(rows[4])
  for i, ch in ipairs(cs) do
    local shown = (k.shift and not k.symbols) and ch:upper() or ch
    add(4, 1.5 + i - 1, 1, "ch:" .. shown, shown)
  end
  add(4, 8.5, 1.5, "back", "Delete")
  add(5, 0, 1.5, "layer", k.symbols and "abc" or "?123")
  add(5, 1.5, 1, "ch:.", ".")
  add(5, 2.5, 3.5, "ch: ", "space")
  add(5, 6, 1.5, "clear", "Clear")
  add(5, 7.5, 2.5, "done", "Save")
  return out
end

function M.start(opts)
  M.open = true
  M.state = {title = opts.title, secret = opts.secret, hint = opts.hint, text = "", shift = false, symbols = false,
             show = false, on_done = opts.on_done, held = nil}
end

function M.close()
  M.open = false
  M.state = nil
end

local function type_text(s)
  local k = M.state
  if #k.text + #s > 256 then return end
  k.text = k.text .. s
  if k.shift and #s == 1 then k.shift = false end
end

local function backspace()
  local k = M.state
  local off = utf8.offset(k.text, -1)
  if off then k.text = k.text:sub(1, off - 1) end
end

-- Returns "done", "cancel" or nil.
local function act(id)
  local k = M.state
  if id:sub(1, 3) == "ch:" then
    type_text(id:sub(4))
  elseif id == "back" then
    backspace()
  elseif id == "shift" then
    if not k.symbols then k.shift = not k.shift end
  elseif id == "layer" then
    k.symbols, k.shift = not k.symbols, false
  elseif id == "clear" then
    k.text = ""
  elseif id == "show" then
    k.show = not k.show
  elseif id == "cancel" then
    return "cancel"
  elseif id == "done" then
    return "done"
  end
end

local function top_buttons()
  local k = M.state
  local out = {{id = "cancel", label = "Cancel", x = 6, y = 8, w = 112, h = 40}}
  if k.secret then out[#out + 1] = {id = "show", label = k.show and "Hide" or "Show", x = W - 6 - 112, y = 8, w = 112, h = 40} end
  return out
end

local function target_at(x, y)
  for _, b in ipairs(top_buttons()) do
    if ui.inside(b, x, y) then return b.id end
  end
  for _, b in ipairs(M.keys()) do
    if ui.inside(b, x, y) then return b.id end
  end
end

local function finish(result)
  local k = M.state
  local text = k.text
  local done = k.on_done
  M.close()
  if result == "done" and done then done(text) end
end

function M.press(touch, x, y)
  local k = M.state
  if k.touch then return end
  local id = target_at(x, y)
  k.touch, k.down = touch, id
  if id == "back" then k.held = {at = love.timer.getTime() + REPEAT_AFTER} end
end

function M.move(touch, x, y)
  local k = M.state
  if k.touch ~= touch then return end
  if target_at(x, y) ~= k.down then
    k.down, k.held = nil, nil
  end
end

function M.release(touch)
  local k = M.state
  if not k or k.touch ~= touch then return end
  local id, repeated = k.down, k.repeated
  k.touch, k.down, k.held, k.repeated = nil, nil, nil, nil
  if not id or repeated then return end
  local result = act(id)
  if result then finish(result) end
  return id
end

function M.pressed() return M.open and M.state.down end

function M.textinput(text)
  if M.open and text:match("^[%g ]+$") then type_text(text) end
end

function M.key(key)
  if not M.open then return false end
  if key == "backspace" then
    backspace()
  elseif key == "return" or key == "kpenter" then
    finish("done")
  elseif key == "escape" then
    finish("cancel")
  end
  return true
end

function M.tick(now)
  local k = M.state
  if not (M.open and k.held) then return false end
  if now >= k.held.at then
    backspace()
    k.held.at = now + REPEAT_EVERY
    k.repeated = true
    return true
  end
  return false
end

function M.animating()
  return M.open and M.state.held ~= nil
end

function M.draw()
  local k = M.state
  lg.setScissor(0, 0, W, H)
  ui.shape(0, 0, W, H, 0, c.bg)
  for _, b in ipairs(top_buttons()) do
    ui.button(b, b.label, k.down == b.id, 16)
  end
  ui.text(k.title, 124, 17, 18, c.text, "center", W - 248, true)
  local shown = k.secret and not k.show and string.rep("•", #chars(k.text)) or k.text
  ui.card(6, 54, W - 12, 40, c.card)
  local font = ui.font(20)
  if shown == "" then
    ui.text(k.hint or "", 18, 63, 18, c.note)
  else
    while font:getWidth(shown) > W - 48 do shown = shown:sub((utf8.offset(shown, 2) or 2)) end
    ui.text(shown, 18, 62, 20, c.text)
    local cx = 18 + font:getWidth(shown) + 2
    ui.set(c.accent)
    lg.rectangle("fill", cx, 62, 2, 24)
  end
  for _, b in ipairs(M.keys()) do
    local pressed = k.down == b.id
    local style = (b.id == "done" and "accent") or ((b.id == "shift" and k.shift) and "accent") or nil
    local label = b.label
    ui.button(b, label, pressed, label:sub(1, 3) == "spa" and 14 or (#label > 2 and 15 or 22), style)
  end
  lg.setScissor()
end

return M
