-- SPDX-License-Identifier: GPL-3.0-or-later
-- On-screen keyboard: layers, focus movement and hit testing. Rows are 10 units wide; every printable ASCII character
-- is on one of the layers. Plain Lua, no LÖVE.
local M = {}

local function chars(s, upper)
  local row = {}
  for c in s:gmatch(".") do
    local ch = upper and c:upper() or c
    row[#row + 1] = {label = ch, char = ch, w = 1}
  end
  return row
end

local function join(...)
  local out = {}
  for _, part in ipairs({...}) do
    if part.label then out[#out + 1] = part else for _, k in ipairs(part) do out[#out + 1] = k end end
  end
  return out
end

local SHIFT = {id = "shift", label = "Shift", w = 1.5}
local BACK = {id = "back", label = "Delete", w = 1.5}

function M.rows(layer)
  if layer == "sym" then
    return {
      chars("1234567890"),
      chars("!@#$%^&*()"),
      chars("-_=+[]{};:"),
      join({id = "shift", label = "Shift", w = 1.5, disabled = true}, chars("'\",./?\\"), BACK),
      join({id = "abc", label = "abc", w = 2}, chars("|~`<>"), {id = "space", label = "Space", char = " ", w = 3}),
    }
  end
  local upper = layer == "ABC"
  return {
    chars("1234567890"),
    chars("qwertyuiop", upper),
    join(chars("asdfghjkl", upper), {label = "@", char = "@", w = 1}),
    join(SHIFT, chars("zxcvbnm", upper), BACK),
    join({id = "sym", label = "#+=", w = 2}, {id = "space", label = "Space", char = " ", w = 6}, chars(".-")),
  }
end

local K = {}
K.__index = K

function M.new()
  local k = setmetatable({layer = "abc", row = 2, col = 1, on_top = false}, K)
  k.grid = M.rows(k.layer)
  return k
end

function K:focused()
  return self.grid[self.row][self.col]
end

local function center(row, col)
  local x = 0
  for i = 1, col - 1 do x = x + row[i].w end
  return x + row[col].w / 2
end

local function nearest(row, x)
  local best, dist = 1, math.huge
  for i = 1, #row do
    local d = math.abs(center(row, i) - x)
    if d < dist then best, dist = i, d end
  end
  return best
end

-- Moves the focus; returns "top" when it leaves the keyboard upwards, "bottom" when it leaves it downwards.
function K:move(dir)
  if self.on_top then
    if dir == "down" then self.on_top = false end
    return
  end
  local row = self.grid[self.row]
  if dir == "left" then
    self.col = self.col > 1 and self.col - 1 or #row
  elseif dir == "right" then
    self.col = self.col < #row and self.col + 1 or 1
  elseif dir == "up" or dir == "down" then
    local target = self.row + (dir == "up" and -1 or 1)
    if target < 1 then
      self.on_top = true
      return "top"
    end
    if target > #self.grid then return "bottom" end
    self.col = nearest(self.grid[target], center(row, self.col))
    self.row = target
  end
end

function K:set_layer(layer)
  local x = center(self.grid[self.row], self.col)
  self.layer = layer
  self.grid = M.rows(layer)
  self.col = nearest(self.grid[self.row], x)
end

-- Returns the character to add, "back", or nil for keys that only change the keyboard.
function K:press(key)
  key = key or self:focused()
  if key.disabled then return nil end
  if key.id == "shift" then
    self:set_layer(self.layer == "ABC" and "abc" or "ABC")
  elseif key.id == "sym" then
    self:set_layer("sym")
  elseif key.id == "abc" then
    self:set_layer("abc")
  elseif key.id == "back" then
    return "back"
  else
    return key.char
  end
end

-- Rectangles of every key for a keyboard drawn at x, y in w x h.
function K:layout(x, y, w, h, gap)
  local rows = #self.grid
  local kh = (h - gap * (rows - 1)) / rows
  local unit = (w - gap * 9) / 10
  local out = {}
  for r, row in ipairs(self.grid) do
    local kx = x
    for c, key in ipairs(row) do
      local kw = unit * key.w + gap * (key.w - 1)
      out[#out + 1] = {key = key, row = r, col = c, x = kx, y = y + (r - 1) * (kh + gap), w = kw, h = kh}
      kx = kx + kw + gap
    end
  end
  return out
end

function K:hit(rects, px, py)
  for _, r in ipairs(rects) do
    if px >= r.x and px < r.x + r.w and py >= r.y and py < r.y + r.h then
      self.row, self.col, self.on_top = r.row, r.col, false
      return r.key
    end
  end
end

return M
