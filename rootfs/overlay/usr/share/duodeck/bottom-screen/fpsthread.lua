-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread: runs fps.lua and forwards its frame intervals in milliseconds, in batches of about half a second.
require("love.thread")
require("love.timer")
local proc = require("proc")
local qid, dir = ...
local out = love.thread.getChannel("fps_out")
local seen, batch, last = {}, {}, love.timer.getTime()

proc.lines("exec luajit '" .. dir:gsub("'", "'\\''") .. "/fps.lua' " .. tonumber(qid), function(line)
  if line == "gone" then
    out:push({gone = true})
    return
  end
  local pid, ns = line:match("^(%d+) (%S+)$")
  ns = tonumber(ns)
  -- A client's first interval spans the time before it drew anything.
  if pid and ns and ns > 0 and ns < 1e12 then
    if seen[pid] then batch[#batch + 1] = ns / 1e6 end
    seen[pid] = true
  end
  local now = love.timer.getTime()
  if now - last >= 0.5 then
    if #batch > 0 then out:push({frames = batch}) end
    batch, last = {}, now
  end
end)
