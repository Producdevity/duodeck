-- SPDX-License-Identifier: GPL-3.0-or-later
-- Where the two trackpads are on the 640x480 bottom screen. Read by pages.lua and by pads.lua.
-- A finger that lands above the tab strip drives the pad on its half of the screen; its position is measured inside
-- that pad's square and held at the edge outside it.
return {
  split = 320,
  strip = 416,
  left = {x = 12, y = 40, w = 296, h = 296},
  right = {x = 332, y = 40, w = 296, h = 296},
  -- A touch shorter than this that moved less than tap_move pixels is a click.
  tap_time = 0.2,
  tap_move = 12,
  -- How long a tap holds the pad's click down.
  click_time = 0.06,
  -- A touch that starts this soon after a tap on the same pad holds the click until it lifts.
  again_time = 0.3,
}
