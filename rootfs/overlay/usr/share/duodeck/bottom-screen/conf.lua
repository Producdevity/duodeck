-- SPDX-License-Identifier: GPL-3.0-or-later
function love.conf(t)
  t.identity = "duodeck-bottom-screen"
  t.version = "11.0"
  t.console = false
  t.window.title = "DuoDeck Bottom"
  t.window.width = 640
  t.window.height = 480
  t.window.borderless = true
  t.window.resizable = false
  t.window.vsync = 0
  t.window.msaa = 0
  t.window.highdpi = false
  t.modules.audio = false
  t.modules.sound = false
  t.modules.joystick = false
  t.modules.physics = false
  t.modules.video = false
end
