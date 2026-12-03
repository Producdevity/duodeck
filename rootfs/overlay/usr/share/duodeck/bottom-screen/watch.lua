-- SPDX-License-Identifier: GPL-3.0-or-later
-- Thread: forwards changes of gamescope's focus properties on the first X server's root window, one line each.
require("love.thread")
local proc = require("proc")
local out = love.thread.getChannel("root_props")
proc.lines("xprop -root -spy GAMESCOPE_FOCUSED_APP GAMESCOPE_FOCUSABLE_APPS", function(line) out:push(line) end)
out:push("EOF")
