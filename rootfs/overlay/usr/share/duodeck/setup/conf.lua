-- SPDX-License-Identifier: GPL-3.0-or-later
function love.conf(t)
  t.identity = "duodeck-setup"
  t.version = "11.0"
  t.console = false
  t.window.title = "DuoDeck Setup"
  t.window.width = 640
  t.window.height = 480
  t.window.borderless = true
  t.window.resizable = false
  t.window.vsync = 1
  t.window.msaa = 0
  t.window.highdpi = false
  t.modules.audio = false
  t.modules.sound = false
  t.modules.physics = false
  t.modules.video = false
end
