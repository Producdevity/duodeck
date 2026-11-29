-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread body: runs shell commands from the request channel. A job with stream = true sends each output line as it
-- comes, then done; any other job sends its whole output once.
local requests, results = ...
while true do
  local job = requests:demand()
  if not job.cmd then break end
  local pipe = io.popen(job.cmd)
  if job.stream then
    for line in pipe:lines() do results:push({id = job.id, line = line}) end
    pipe:close()
    results:push({id = job.id, done = true})
  else
    local out = pipe:read("*a")
    pipe:close()
    results:push({id = job.id, out = out})
  end
end
