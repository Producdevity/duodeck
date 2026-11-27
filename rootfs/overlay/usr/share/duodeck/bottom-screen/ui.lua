-- SPDX-License-Identifier: GPL-3.0-or-later
-- Colours, fonts and the few shapes the pages are made of. Everything is laid out for 640x480.
local lg = love.graphics

local M = {}

M.color = {
  bg = {0.055, 0.067, 0.086},
  card = {0.090, 0.110, 0.141},
  raised = {0.137, 0.169, 0.220},
  line = {0.200, 0.240, 0.310},
  text = {0.925, 0.941, 0.961},
  dim = {0.560, 0.612, 0.690},
  teal = {0.255, 0.824, 0.792},
  amber = {1.000, 0.702, 0.282},
  green = {0.376, 0.835, 0.490},
  red = {1.000, 0.376, 0.376},
}

local FONT = "/usr/share/fonts/TTF/DejaVuSans.ttf"
local FONT_BOLD = "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"
local data, cache = {}, {}

local function load_data(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return love.filesystem.newFileData(s, path:match("[^/]+$"))
end

-- DejaVu covers far more characters than LÖVE's own font; without it the built-in one is used.
function M.font(size, bold)
  local key = size .. (bold and "b" or "")
  if not cache[key] then
    local path = bold and FONT_BOLD or FONT
    if data[path] == nil then data[path] = load_data(path) or false end
    cache[key] = data[path] and lg.newFont(data[path], size) or lg.newFont(size)
  end
  return cache[key]
end

function M.set(c, a)
  lg.setColor(c[1], c[2], c[3], a or 1)
end

-- Shortens text with an ellipsis until it fits.
function M.fit(font, text, width)
  if font:getWidth(text) <= width then return text end
  local utf8 = require("utf8")
  while #text > 0 and font:getWidth(text .. "…") > width do
    text = text:sub(1, (utf8.offset(text, -1) or 2) - 1)
  end
  return text .. "…"
end

function M.text(text, x, y, size, color, align, width, bold)
  lg.setFont(M.font(size, bold))
  M.set(color or M.color.text)
  if align then
    lg.printf(text, x, y, width, align)
  else
    lg.print(text, x, y)
  end
end

function M.card(x, y, w, h, color)
  M.set(color or M.color.card)
  lg.rectangle("fill", x, y, w, h, 14, 14)
end

function M.bar(x, y, w, h, frac, color)
  frac = math.max(0, math.min(1, frac or 0))
  M.set(M.color.raised)
  lg.rectangle("fill", x, y, w, h, h / 2, h / 2)
  if frac > 0 then
    M.set(color or M.color.teal)
    lg.rectangle("fill", x, y, math.max(h, w * frac), h, h / 2, h / 2)
  end
end

function M.button(b, label, pressed, color)
  M.set(pressed and M.color.line or M.color.raised)
  lg.rectangle("fill", b.x, b.y, b.w, b.h, 14, 14)
  if color then
    M.set(color)
    lg.rectangle("fill", b.x, b.y + b.h - 6, b.w, 6, 3, 3)
  end
  local font = M.font(b.size or 36, true)
  lg.setFont(font)
  M.set(M.color.text)
  local _, lines = label:gsub("\n", "\n")
  local height = font:getHeight() * (lines + 1)
  lg.printf(label, b.x, b.y + (b.h - height) / 2, b.w, "center")
end

function M.inside(b, x, y)
  return x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h
end

function M.bytes(n)
  if n >= 2 ^ 30 then return string.format("%.1f GB", n / 2 ^ 30) end
  return string.format("%d MB", math.floor(n / 2 ^ 20 + 0.5))
end

function M.duration(seconds)
  local m = math.max(0, math.floor(seconds / 60))
  if m < 60 then return m .. " min" end
  return string.format("%d h %02d min", math.floor(m / 60), m % 60)
end

return M
