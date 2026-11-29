-- SPDX-License-Identifier: GPL-3.0-or-later
-- DuoDeck's first-start screen (app.lua). It draws with the bottom-screen app's ui.lua; Steam is not installed yet,
-- so that falls back to Liberation Sans.
package.loaded.sys = {steam_root = function() return "/nonexistent" end}
package.path = "/usr/share/duodeck/bottom-screen/?.lua;" .. package.path
local app = require("app")
love.load, love.update, love.draw, love.quit = app.load, app.update, app.draw, app.quit
