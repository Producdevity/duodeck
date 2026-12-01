-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread: runs shell commands one after another; started with the names of its request and result channels.
require("love.thread")
local proc = require("proc")
local req_name, res_name = ...
local req, res = love.thread.getChannel(req_name), love.thread.getChannel(res_name)
while true do
  local job = req:demand()
  if job == "quit" then return end
  res:push({id = job.id, out = proc.run(job.cmd)})
end
