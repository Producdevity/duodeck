-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread: runs shell commands one after another so the main thread never waits for one.
require("love.thread")
local proc = require("proc")
local req, res = love.thread.getChannel("run_req"), love.thread.getChannel("run_res")
while true do
  local job = req:demand()
  if job == "quit" then return end
  res:push({id = job.id, out = proc.run(job.cmd)})
end
