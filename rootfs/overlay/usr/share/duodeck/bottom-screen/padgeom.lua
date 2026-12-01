-- SPDX-License-Identifier: GPL-3.0-or-later
-- Where the two trackpads are on the 640x480 bottom screen. Read by pages.lua and by pads.lua.
return {
  split = 320,
  strip = 416,
  left = {x = 12, y = 40, w = 296, h = 296},
  right = {x = 332, y = 40, w = 296, h = 296},
  -- A touch shorter than tap_time that moved less than tap_move px is a click.
  tap_time = 0.2,
  tap_move = 12,
  click_time = 0.06,
  -- A touch within again_time of a tap on the same pad holds the click until it lifts.
  again_time = 0.3,
}
