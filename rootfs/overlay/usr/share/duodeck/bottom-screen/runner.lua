-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread: runs shell commands one after another so the main thread never waits for one. Started with the names of
-- its request and result channels; each lane has its own thread, so a slow command does not hold up another lane.
require("love.thread")
local proc = require("proc")
local req_name, res_name = ...
local req, res = love.thread.getChannel(req_name), love.thread.getChannel(res_name)
while true do
  local job = req:demand()
  if job == "quit" then return end
  res:push({id = job.id, out = proc.run(job.cmd)})
end
