-- SPDX-License-Identifier: GPL-3.0-or-later
-- GPU load from the DRM fdinfo of every process with the render node open: panfrost (with profiling on,
-- 70-duodeck-gpu-load.rules) reports each client's busy time per engine as "drm-engine-<name>: <ns> ns". The load is
-- the busiest engine's share of the time between two samples. Every read walks the client's buffers in the kernel, so
-- each client is read through one of its fds only.
local ffi = require("ffi")
local sys = require("sys")
require("libc")

local RESCAN, YOUNG = 5, 30

local M = {}
local files, checked, scanned_at = {}, {}, -1e9
-- One fdinfo path per client id; fresh holds render fds found since the last read, whose clients may be new.
local by_client, fresh, relearn = {}, {}, true
local prev, prev_t
local link = ffi.new("char[64]")

local function render_fds(pid)
  local out = {}
  local dir = "/proc/" .. pid .. "/fd/"
  for _, fd in ipairs(sys.list(dir)) do
    local n = tonumber(ffi.C.readlink(dir .. fd, link, 64))
    if n and n > 0 and ffi.string(link, n):find("^/dev/dri/renderD") then out[#out + 1] = "/proc/" .. pid .. "/fdinfo/" .. fd end
  end
  return out
end

-- A process is looked at once, and again on each rescan while it is younger than YOUNG seconds: a game opens the GPU
-- some time after it starts.
local function rescan(now)
  scanned_at = now
  local alive = {}
  for _, pid in ipairs(sys.list("/proc")) do
    if pid:match("^%d+$") then
      alive[pid] = true
      local c = checked[pid]
      if not c or (not files[pid] and now - c < YOUNG) then
        checked[pid] = checked[pid] or now
        local fds = render_fds(pid)
        files[pid] = #fds > 0 and fds or nil
        for _, path in ipairs(fds) do fresh[#fresh + 1] = path end
      end
    end
  end
  for pid in pairs(checked) do
    if not alive[pid] then checked[pid], files[pid] = nil, nil end
  end
end

local function engines_of(text)
  local engines = {}
  for name, ns in text:gmatch("drm%-engine%-([%w%-]+):%s*(%d+)") do engines[name] = tonumber(ns) end
  return engines
end

local function read_clients()
  if relearn then
    by_client, fresh, relearn = {}, {}, false
    for _, fds in pairs(files) do
      for _, path in ipairs(fds) do fresh[#fresh + 1] = path end
    end
  end
  local clients = {}
  for id, path in pairs(by_client) do
    local text = sys.read(path)
    if text and text:match("drm%-client%-id:%s*(%d+)") == id then
      clients[id] = engines_of(text)
    else
      -- The fd closed; the client may live on in another fd or process.
      by_client[id], relearn = nil, true
    end
  end
  for _, path in ipairs(fresh) do
    local text = sys.read(path)
    local id = text and text:match("drm%-client%-id:%s*(%d+)")
    if id and not by_client[id] then
      clients[id], by_client[id] = engines_of(text), path
    end
  end
  fresh = {}
  return clients
end

-- Percent busy since the previous call, or nil until there are two samples or when no client reports engines.
function M.sample(now)
  if now - scanned_at >= RESCAN then rescan(now) end
  local cur = read_clients()
  local load
  if prev and now > prev_t then
    local busy = {}
    for id, engines in pairs(cur) do
      local before = prev[id]
      if before then
        for name, ns in pairs(engines) do
          if before[name] and ns >= before[name] then busy[name] = (busy[name] or 0) + ns - before[name] end
        end
      end
    end
    for _, ns in pairs(busy) do
      load = math.max(load or 0, math.min(100, ns / ((now - prev_t) * 1e9) * 100))
    end
  end
  prev, prev_t = cur, now
  return load
end

function M.reset()
  prev, prev_t = nil, nil
end

return M
