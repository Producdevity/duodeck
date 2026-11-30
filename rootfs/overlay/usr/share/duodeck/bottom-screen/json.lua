-- SPDX-License-Identifier: GPL-3.0-or-later
-- JSON decoder for the output of duodeck-emulators --json. Returns nil on malformed input.
local M = {}

local escapes = {['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t"}

local function utf8_of(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
  if cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local function skip(s, i)
  return s:find("[^ \t\r\n]", i) or #s + 1
end

local value

local function string_at(s, i)
  local out, j = {}, i + 1
  while true do
    local k = s:find('["\\]', j)
    if not k then error("unterminated string") end
    out[#out + 1] = s:sub(j, k - 1)
    if s:sub(k, k) == '"' then return table.concat(out), k + 1 end
    local e = s:sub(k + 1, k + 1)
    if e == "u" then
      local cp = tonumber(s:sub(k + 2, k + 5), 16)
      if not cp then error("bad escape") end
      j = k + 6
      if cp >= 0xD800 and cp < 0xDC00 and s:sub(j, j + 1) == "\\u" then
        local low = tonumber(s:sub(j + 2, j + 5), 16)
        if low and low >= 0xDC00 and low < 0xE000 then
          cp = 0x10000 + (cp - 0xD800) * 1024 + (low - 0xDC00)
          j = j + 6
        end
      end
      out[#out + 1] = utf8_of(cp)
    else
      if not escapes[e] then error("bad escape") end
      out[#out + 1] = escapes[e]
      j = k + 2
    end
  end
end

function value(s, i)
  i = skip(s, i)
  local ch = s:sub(i, i)
  if ch == "{" then
    local t = {}
    i = skip(s, i + 1)
    if s:sub(i, i) == "}" then return t, i + 1 end
    while true do
      local key
      i = skip(s, i)
      if s:sub(i, i) ~= '"' then error("object key expected") end
      key, i = string_at(s, i)
      i = skip(s, i)
      if s:sub(i, i) ~= ":" then error("colon expected") end
      t[key], i = value(s, i + 1)
      i = skip(s, i)
      local d = s:sub(i, i)
      if d == "}" then return t, i + 1 end
      if d ~= "," then error("comma expected") end
      i = i + 1
    end
  elseif ch == "[" then
    local t, n = {}, 0
    i = skip(s, i + 1)
    if s:sub(i, i) == "]" then return t, i + 1 end
    while true do
      n = n + 1
      t[n], i = value(s, i)
      i = skip(s, i)
      local d = s:sub(i, i)
      if d == "]" then return t, i + 1 end
      if d ~= "," then error("comma expected") end
      i = i + 1
    end
  elseif ch == '"' then
    return string_at(s, i)
  end
  local lit = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
  if lit and #lit > 0 then return tonumber(lit), i + #lit end
  for word, v in pairs({["true"] = true, ["false"] = false}) do
    if s:sub(i, i + #word - 1) == word then return v, i + #word end
  end
  if s:sub(i, i + 3) == "null" then return nil, i + 4 end
  error("unexpected character")
end

function M.decode(s)
  local ok, v = pcall(function()
    local result, i = value(s, 1)
    if skip(s, i) <= #s then error("trailing text") end
    return result
  end)
  if ok then return v end
  return nil
end

return M
