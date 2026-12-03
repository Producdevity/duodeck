-- SPDX-License-Identifier: GPL-3.0-or-later
-- Colours, fonts and shapes following the look of Steam's gamepad UI; the values come from steamui/css/sp.css of the
-- installed client. Laid out for 640x480.
local lg = love.graphics

local M = {}

M.color = {
  bg = {0.055, 0.078, 0.106},
  card = {0.137, 0.149, 0.180},
  raised = {0.239, 0.267, 0.314},
  line = {1, 1, 1, 0.10},
  track = {1, 1, 1, 0.15},
  button = {1, 1, 1, 0.15},
  text = {1, 1, 1},
  sub = {0.839, 0.851, 0.863},
  body = {0.675, 0.698, 0.722},
  dim = {0.545, 0.573, 0.604},
  note = {0.388, 0.420, 0.455},
  accent = {0.102, 0.624, 1.000},
  amber = {1.000, 0.784, 0.173},
  green = {0.349, 0.749, 0.251},
  red = {0.871, 0.212, 0.094},
  off = {0.404, 0.439, 0.482},
}

M.radius = 4
M.radius_button = 2

-- Motiva Sans is what Steam uses, but the client ships it only inside clientui.uifont, which cannot be loaded. If
-- plain files with these names exist under the Steam install they are used; otherwise Liberation Sans (Steam's own
-- fallback, Helvetica, resolves to it), then DejaVu Sans, then LÖVE's built-in font.
local MAX_FONT_BYTES = 3 * 2 ^ 20
local FAMILIES = {
  {
    regular = {"clientui/fonts/MotivaSans-Regular.ttf", "steamui/fonts/MotivaSans-Regular.ttf", "clientui/fonts/MotivaSans-Regular.otf"},
    bold = {"clientui/fonts/MotivaSans-Bold.ttf", "steamui/fonts/MotivaSans-Bold.ttf", "clientui/fonts/MotivaSans-Bold.otf"},
    steam = true,
  },
  {
    regular = {"/usr/share/fonts/liberation/LiberationSans-Regular.ttf"},
    bold = {"/usr/share/fonts/liberation/LiberationSans-Bold.ttf"},
    -- LÖVE 11 applies no kerning with this font: these are the bold face's pairs among capitals, digits and space from its kern
    -- table (version 2.1.5), in units of 1/2048 em.
    label_kern = {
      [" A"] = -76, [" Y"] = -37, ["11"] = -113, ["A "] = -76, AT = -152, AV = -152, AW = -113, AY = -188, FA = -113,
      ["L "] = -37, LT = -152, LV = -152, LW = -113, LY = -188, ["P "] = -37, PA = -152, RV = -37, RW = -37, RY = -76,
      TA = -152, TO = -37, VA = -152, WA = -113, ["Y "] = -37, YA = -188,
    },
  },
  {
    regular = {"/usr/share/fonts/TTF/DejaVuSans.ttf"},
    bold = {"/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"},
  },
}
local data, cache = nil, {}

local function load_data(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  f:seek("set", 0)
  local s = size <= MAX_FONT_BYTES and f:read("*a")
  f:close()
  if not s then return nil end
  return love.filesystem.newFileData(s, path:match("[^/]+$"))
end

local function first(paths, root)
  for _, p in ipairs(paths) do
    local d = load_data(p:sub(1, 1) == "/" and p or (root .. "/" .. p))
    if d then return d end
  end
end

local function pick_fonts()
  local root = require("sys").steam_root()
  for _, fam in ipairs(FAMILIES) do
    local regular, bold = first(fam.regular, root), first(fam.bold, root)
    if regular and bold then return {regular = regular, bold = bold, label_kern = fam.label_kern} end
  end
  return {}
end

function M.font(size, bold)
  local key = size .. (bold and "b" or "")
  if not cache[key] then
    data = data or pick_fonts()
    local d = bold and data.bold or data.regular
    cache[key] = d and lg.newFont(d, size) or lg.newFont(size)
  end
  return cache[key]
end

function M.set(c, a)
  lg.setColor(c[1], c[2], c[3], a or c[4] or 1)
end

function M.fit(font, text, width)
  if font:getWidth(text) <= width then return text end
  local utf8 = require("utf8")
  while #text > 0 and font:getWidth(text .. "…") > width do
    text = text:sub(1, (utf8.offset(text, -1) or 2) - 1)
  end
  return text .. "…"
end

-- Glyphs are drawn at whole pixels: LÖVE does not snap them, and half-pixel offsets blur the text.
local function put_text(font, text, x, y, width, align)
  local w = font:getWidth(text)
  if align and (text:find("\n", 1, true) or w > width) then
    lg.printf(text, x, math.floor(y + 0.5), width, align)
    return
  end
  if align == "center" then
    x = x + (width - w) / 2
  elseif align == "right" then
    x = x + width - w
  end
  lg.print(text, math.floor(x + 0.5), math.floor(y + 0.5))
end

function M.text(text, x, y, size, color, align, width, bold)
  local font = M.font(size, bold)
  lg.setFont(font)
  M.set(color or M.color.text)
  put_text(font, text, x, y, width, align)
end

function M.clock(text, x, y, size, color, width)
  local time, suffix = text:match("^(%S+)%s+(%a+)$")
  if not time then
    M.text(text, x, y, size, color, width and "center", width, true)
    return
  end
  local big, small = M.font(size, true), M.font(math.floor(size * 0.4), true)
  local gap = math.floor(size * 0.12)
  local total = big:getWidth(time) + gap + small:getWidth(suffix)
  if width then x = x + (width - total) / 2 end
  M.text(time, x, y, size, color, nil, nil, true)
  M.text(suffix, x + big:getWidth(time) + gap, y + big:getBaseline() - small:getBaseline(), math.floor(size * 0.4), M.color.dim, nil, nil, true)
end

-- Steam adds 0.5 px between letters; on this pixel grid that rounds to uneven 1 and 2 px gaps, so this adds a whole pixel.
-- Each label is laid out once: printing it glyph by glyph on every redraw was the costliest part of drawing a page.
local labels, label_count = {}, 0

local function layout_label(text, gap)
  local font = M.font(13, true)
  local glyphs = lg.newText(font)
  -- Without kerning the gap after P in TRACKPADS read as a space ("TRACKP ADS").
  local kern, em = data.label_kern or {}, 13 / 2048
  local pos, prev = 0, nil
  for ch in text:upper():gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if prev then pos = pos + gap + (kern[prev .. ch] or 0) * em end
    glyphs:add(ch, math.floor(pos + 0.5), 0)
    pos = pos + font:getWidth(ch)
    prev = ch
  end
  return {glyphs = glyphs, width = pos}
end

function M.label(text, x, y, color, align, width, gap)
  gap = gap or 1
  local key = gap .. "\0" .. text
  local l = labels[key]
  if not l then
    if label_count >= 128 then labels, label_count = {}, 0 end
    l = layout_label(text, gap)
    labels[key], label_count = l, label_count + 1
  end
  local px = x
  if align == "right" then
    px = x + width - l.width
  elseif align == "center" then
    px = x + (width - l.width) / 2
  end
  M.set(color or M.color.dim)
  lg.draw(l.glyphs, math.floor(px + 0.5), y)
end

-- Opaque shapes get a hairline in their own colour that anti-aliases the edge: the window has no MSAA.
function M.shape(x, y, w, h, r, color, a)
  M.set(color, a)
  lg.rectangle("fill", x, y, w, h, r, r)
  if (a or color[4] or 1) < 1 then return end
  lg.setLineWidth(1)
  lg.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1, r, r)
end

function M.circle(cx, cy, r, color, a)
  M.set(color, a)
  lg.circle("fill", cx, cy, r)
  if (a or color[4] or 1) < 1 then return end
  lg.setLineWidth(1)
  lg.circle("line", cx, cy, r)
end

function M.card(x, y, w, h, color)
  M.shape(x, y, w, h, M.radius, color or M.color.card)
end

function M.bar(x, y, w, h, frac, color)
  frac = math.max(0, math.min(1, frac or 0))
  M.shape(x, y, w, h, h / 2, M.color.track)
  if frac > 0 then M.shape(x, y, math.max(h, w * frac), h, h / 2, color or M.color.accent) end
end

function M.slider(x, y, w, frac, color, dimmed)
  frac = math.max(0, math.min(1, frac or 0))
  local cx = x + 12 + (w - 24) * frac
  M.shape(x, y - 3, w, 6, 3, M.color.track)
  M.shape(x, y - 3, math.max(6, cx - x), 6, 3, dimmed and M.color.off or color or M.color.accent)
  M.circle(cx, y + 1, 15, {0, 0, 0}, 0.10)
  M.circle(cx, y + 1, 13, {0, 0, 0}, 0.14)
  M.circle(cx, y, 12, dimmed and M.color.dim or M.color.text)
end

-- The gamepad toggle is 38x22 in sp.css; drawn at 56x32.
function M.toggle(x, y, on, disabled)
  local rail = disabled and M.color.off or (on and M.color.accent or M.color.track)
  M.shape(x, y, 56, 32, 16, rail)
  local cx = on and x + 40 or x + 16
  M.circle(cx, y + 16, 18, {0, 0, 0}, 0.12)
  M.circle(cx, y + 16, 17, {0, 0, 0}, 0.16)
  M.circle(cx, y + 16, 16, disabled and M.color.dim or M.color.text)
end

function M.button(b, label, pressed, size, style)
  local face = pressed and M.color.text or (style == "accent" and M.color.accent) or (style == "off" and {1, 1, 1, 0.06}) or M.color.button
  M.shape(b.x, b.y, b.w, b.h, M.radius_button, face)
  local font = M.font(size or b.size or 18, true)
  lg.setFont(font)
  M.set(pressed and M.color.card or (style == "off" and M.color.off) or (style == "accent" and M.color.text) or {0.863, 0.871, 0.875})
  local _, lines = label:gsub("\n", "\n")
  local height = font:getHeight() * (lines + 1)
  put_text(font, M.fit(font, label, b.w - 16), b.x, b.y + (b.h - height) / 2, b.w, "center")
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
