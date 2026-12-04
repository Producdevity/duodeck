-- SPDX-License-Identifier: GPL-3.0-or-later
-- Where the two trackpads are on the 640x480 bottom screen. Read by pages.lua and by pads.lua.
return {
  pad_split_x = 320,
  strip_top_y = 416,
  left = {x = 12, y = 60, w = 296, h = 296},
  right = {x = 332, y = 60, w = 296, h = 296},
  tap_max_s = 0.2,
  tap_max_move_px = 12,
  click_hold_s = 0.06,
  retap_window_s = 0.3,
}
