-- SPDX-License-Identifier: GPL-3.0-or-later
-- The first-start screen: shown by duodeck-steam while Steam is not installed. It gets the handheld online (Wi-Fi
-- through NetworkManager, with an on-screen keyboard for touch and controller), then runs duodeck-steam-install and
-- shows its progress. It quits when Steam is installed; duodeck-steam then starts Steam.
local ui = require("ui")
local net = require("net")
local keyboard = require("keyboard")
local lg = love.graphics
local C = ui.color

local A = {
  page = "check",      -- check, wifi, text, connecting, install, done, failed
  networks = nil,      -- nil until the first scan returns
  scanning = false,
  banner = nil,        -- message shown above the network list
  sel = 1,             -- focused row on the network list
  scroll = 0,
  field = "",          -- text being typed
  show = false,        -- password shown in clear
  mode = "password",   -- text page: "password" or "ssid"
  target = nil,        -- {ssid, secure, hidden}
  error = nil,         -- message under the text field
  top = 2,             -- focused button above the keyboard: 1 Show, 2 Connect
  progress = nil,      -- {done, total, part}
  failure = nil,       -- {text, detail}
  fail_sel = 1,
  t = 0,
}
A.kb = keyboard.new()
A.install_cmd = "/usr/local/bin/duodeck-steam-install 2>&1; echo rc=$?"

local W, H = 640, 480
local M_X = 32
local FOOT = 444
local home = os.getenv("HOME") or "/home/steam"
local dl = home .. "/.local/share/Steam/package/dl/"

local function log(...)
  print("duodeck-setup: " .. table.concat({...}, " "))
end

-- Commands run in two threads: one for nmcli and curl, one for the Steam download.
local jobs, pending = {}, {}
local function thread(name)
  local req, res = love.thread.newChannel(), love.thread.newChannel()
  local th = love.thread.newThread(love.filesystem.read("worker.lua") or io.open("worker.lua"):read("*a"))
  th:start(req, res)
  jobs[name] = {thread = th, req = req, res = res}
end

local function run(name, id, cmd, stream)
  if pending[id] then return end
  pending[id] = true
  jobs[name].req:push({id = id, cmd = cmd, stream = stream})
end
A.run = run

-- Pages --------------------------------------------------------------------------------------------------------------

local function go(page)
  A.page = page
  A.pressed = nil
  log("page", page)
end

local function check()
  go("check")
  run("cmd", "online", net.online_cmd)
end

local function scan()
  A.scanning = true
  run("cmd", "scan", net.scan_cmd)
end

local function wifi(banner)
  A.banner = banner
  go("wifi")
  if not A.scanning then scan() end
end

local function rows()
  local list = {}
  for _, n in ipairs(A.networks or {}) do list[#list + 1] = n end
  if A.networks then list[#list + 1] = {other = true} end
  return list
end

local function ask(mode, target)
  A.mode, A.target = mode, target
  A.field, A.error, A.show, A.top = "", nil, false, 2
  A.kb = keyboard.new()
  go("text")
end

local function connect()
  local t = A.target
  A.error = nil
  go("connecting")
  run("cmd", "connect", net.connect_cmd(t.ssid, t.secure and A.field or "", t.hidden))
end

local function choose(row)
  if not row then return end
  if row.other then
    ask("ssid", {hidden = true, secure = true})
  elseif row.secure then
    ask("password", {ssid = row.ssid, secure = true})
  else
    A.target = {ssid = row.ssid, secure = false}
    connect()
  end
end

local function submit()
  if A.mode == "ssid" then
    if A.field == "" then return end
    local ssid = A.field
    ask("password", {ssid = ssid, secure = true, hidden = true})
  else
    -- An empty password on a hidden network means an open one.
    if A.field == "" and not A.target.hidden then
      A.error = "Enter the network's password."
      return
    end
    if A.target.hidden and A.field == "" then A.target.secure = false end
    connect()
  end
end

local function install()
  A.progress = {done = 0, total = 0}
  go("install")
  run("install", "install", A.install_cmd, true)
end

local function back()
  if A.page == "text" then
    if A.field ~= "" then
      A.field = A.field:sub(1, (require("utf8").offset(A.field, -1) or 1) - 1)
    else
      wifi()
    end
  end
end

-- Results ------------------------------------------------------------------------------------------------------------

local install_tail = {}
local function on_result(r)
  if r.id == "online" then
    pending.online = nil
    if net.online(r.out) then
      if A.page == "check" or A.page == "wifi" then install() end
    elseif A.page == "check" then
      local ssid = A.after_connect
      A.after_connect = nil
      wifi(ssid and ("Connected to " .. ssid .. ", but Steam's servers did not answer."))
    end
  elseif r.id == "scan" then
    pending.scan = nil
    A.scanning = false
    if net.scan_failed(r.out) then
      log("scan failed:", (r.out or ""):gsub("\n", " "))
      A.networks = A.networks or {}
    else
      A.networks = net.parse_scan(r.out)
    end
    A.sel = math.min(A.sel, #rows())
  elseif r.id == "connect" then
    pending.connect = nil
    local err = net.connect_error(r.out)
    log("connect", A.target.ssid or "?", err or "ok")
    if err then
      A.error = err
      A.field = ""
      if A.target.secure then go("text") else wifi(err) end
    else
      A.banner = nil
      A.after_connect = A.target.ssid
      check()
    end
  elseif r.id == "install" then
    if r.line then
      log("install:", r.line)
      install_tail[#install_tail + 1] = r.line
      if #install_tail > 6 then table.remove(install_tail, 1) end
      local n, total, block = r.line:match("^== (%d+)/(%d+) (%S+)")
      if n then A.progress.part = block end
    elseif r.done then
      pending.install = nil
      local last = install_tail[#install_tail] or ""
      if last:match("^rc=0") then
        go("done")
        A.done_at = A.t
      else
        local detail = install_tail[#install_tail - 1] or ""
        A.failure = {text = "Steam could not be downloaded", detail = detail}
        A.fail_sel = 1
        go("failed")
      end
    end
  end
end

-- Download progress in bytes: finished parts plus the one being written, against the manifest's sizes.
local manifest, manifest_total
local function poll_progress()
  if not manifest then
    local f = io.open(dl .. "manifest")
    if not f then return end
    manifest, manifest_total = net.parse_manifest(f:read("*a"))
    f:close()
    if #manifest == 0 then manifest = nil return end
  end
  local done = 0
  for _, p in ipairs(manifest) do
    local mark = io.open(dl .. p.file .. ".done")
    if mark then
      mark:close()
      done = done + p.size
    else
      local f = io.open(dl .. p.file)
      if f then
        done = done + math.min(p.size, f:seek("end") or 0)
        f:close()
      end
    end
  end
  A.progress.done, A.progress.total = done, manifest_total
end

-- Input --------------------------------------------------------------------------------------------------------------

local function list_move(d)
  local n = #rows()
  if n == 0 then return end
  A.sel = math.max(1, math.min(n, A.sel + d))
  A.follow = true
end

local function type_char(c)
  if c == "back" then
    back()
  elseif c and #A.field < 63 then
    A.field = A.field .. c
    A.error = nil
  end
end

function A.action(a)
  local p = A.page
  if p == "wifi" then
    if a == "up" then list_move(-1)
    elseif a == "down" then list_move(1)
    elseif a == "accept" then choose(rows()[A.sel])
    elseif a == "refresh" then scan()
    end
  elseif p == "text" then
    local kb = A.kb
    if a == "up" or a == "down" or a == "left" or a == "right" then
      if kb.on_top then
        if a == "left" then A.top = 1 elseif a == "right" then A.top = 2 else kb:move(a) end
      else
        kb:move(a)
      end
    elseif a == "accept" then
      if kb.on_top then
        if A.top == 1 then A.show = not A.show else submit() end
      else
        type_char(kb:press())
      end
    elseif a == "back" then back()
    elseif a == "cancel" then wifi()
    elseif a == "submit" then submit()
    elseif a == "show" then A.show = not A.show
    elseif a == "shift" then kb:press({id = kb.layer == "sym" and "abc" or "shift"})
    end
  elseif p == "failed" then
    if a == "left" then A.fail_sel = 1
    elseif a == "right" then A.fail_sel = 2
    elseif a == "accept" then if A.fail_sel == 1 then install() else wifi() end
    end
  end
end

-- D-pad and stick repeat while held.
local held, held_t = nil, 0
local function press_dir(d)
  held, held_t = d, -0.35
  A.action(d)
end
local function release_dir(d)
  if held == d then held = nil end
end

local PAD = {dpup = "up", dpdown = "down", dpleft = "left", dpright = "right", a = "accept", b = "back",
  x = "shift", start = "submit", back = "cancel"}

function love.gamepadpressed(_, button)
  local a = PAD[button]
  if button == "y" then a = A.page == "wifi" and "refresh" or "show" end
  if button == "b" and A.page == "text" and A.field == "" then a = "cancel" end
  if a == "up" or a == "down" or a == "left" or a == "right" then press_dir(a) elseif a then A.action(a) end
end

function love.gamepadreleased(_, button)
  local a = PAD[button]
  if a then release_dir(a) end
end

local stick = {x = 0, y = 0}
function love.gamepadaxis(_, axis, value)
  if axis ~= "leftx" and axis ~= "lefty" then return end
  local k = axis == "leftx" and "x" or "y"
  local was = stick[k]
  local now = value > 0.6 and 1 or value < -0.6 and -1 or 0
  if now == was then return end
  stick[k] = now
  local dirs = k == "x" and {[-1] = "left", [1] = "right"} or {[-1] = "up", [1] = "down"}
  if was ~= 0 then release_dir(dirs[was]) end
  if now ~= 0 then press_dir(dirs[now]) end
end

local KEYS = {up = "up", down = "down", left = "left", right = "right", ["return"] = "accept", kpenter = "accept",
  escape = "cancel"}
function love.keypressed(key)
  if A.page == "text" then
    if key == "backspace" then A.action("back") return end
    if key == "return" or key == "kpenter" then A.action("submit") return end
    if key == "tab" then A.action("show") return end
  end
  if A.page == "wifi" and key == "f5" then A.action("refresh") return end
  local a = KEYS[key]
  if a then A.action(a) end
end

function love.textinput(t)
  if A.page == "text" then type_char(t) end
end

-- Touch arrives as mouse events (SDL's touch-to-mouse); a drag on the list scrolls it instead of choosing a row.
local hits = {}
local drag
local function hit(x, y)
  for i = #hits, 1, -1 do
    local h = hits[i]
    if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then return h end
  end
end

function love.mousepressed(x, y)
  drag = {x = x, y = y, scroll = A.scroll, moved = false}
  local h = hit(x, y)
  A.pressed = h and h.id
  if h and h.key then
    A.kb:hit({h.rect}, x, y)
    type_char(A.kb:press(h.key))
    A.pressed_at = A.t
  end
end

function love.mousemoved(x, y)
  if not drag then return end
  if math.abs(y - drag.y) > 8 then drag.moved = true end
  if drag.moved and A.page == "wifi" then
    A.scroll = drag.scroll - (y - drag.y)
    A.pressed = nil
  end
end

function love.mousereleased(x, y)
  local d = drag
  drag = nil
  if d and d.moved then
    A.follow = false
    return
  end
  local h = hit(x, y)
  if A.pressed and not (h and h.key) then A.pressed = nil end
  if not h or h.key then return end
  if h.row then
    A.sel = h.row
    choose(rows()[h.row])
  elseif h.action then
    if h.top then A.top = h.top end
    if h.fail then A.fail_sel = h.fail end
    A.action(h.action)
  end
end

-- Drawing ------------------------------------------------------------------------------------------------------------

local function add_hit(t)
  hits[#hits + 1] = t
end

local function header(title, sub)
  ui.label("DuoDeck setup", M_X, 26)
  ui.text(ui.fit(ui.font(26, true), title, W - 2 * M_X), M_X, 44, 26, C.text, nil, nil, true)
  if sub then ui.text(sub, M_X, 82, 15, C.body, "left", W - 2 * M_X) end
end

local function badge(letter, x, y)
  ui.circle(x + 10, y + 10, 10, C.sub)
  ui.text(letter, x, y + 1, 13, C.bg, "center", 20, true)
end

-- The footer of Steam's gamepad UI: button hints on the right. Each hint can also be tapped.
local function footer(hints)
  ui.shape(0, FOOT, W, H - FOOT, 0, {0.035, 0.051, 0.071})
  local x = W - M_X
  for i = #hints, 1, -1 do
    local h = hints[i]
    local font = ui.font(13, true)
    local w = 24 + font:getWidth(h[2]:upper()) + (i == #hints and 0 or 20)
    x = x - w
    badge(h[1], x, FOOT + 8)
    ui.label(h[2], x + 26, FOOT + 11, C.sub)
    add_hit({x = x - 6, y = FOOT, w = w + 6, h = H - FOOT, action = h[3]})
  end
end

local function spinner(cx, cy, r)
  ui.set(C.track)
  lg.setLineWidth(4)
  lg.circle("line", cx, cy, r)
  ui.set(C.accent)
  local a = (A.t * 5) % (2 * math.pi)
  lg.arc("line", "open", cx, cy, r, a, a + 1.4)
end

local function bars(x, y, signal)
  local n = signal >= 75 and 4 or signal >= 50 and 3 or signal >= 25 and 2 or 1
  for i = 1, 4 do
    local h = 4 + i * 4
    ui.shape(x + (i - 1) * 6, y + 16 - h, 4, h, 1, i <= n and C.text or C.track)
  end
end

local function lock(x, y, color)
  ui.set(color)
  lg.setLineWidth(2)
  lg.arc("line", "open", x + 6, y + 6, 4, math.pi, 2 * math.pi)
  lg.line(x + 2, y + 6, x + 2, y + 8)
  lg.line(x + 10, y + 6, x + 10, y + 8)
  ui.shape(x, y + 8, 12, 9, 2, color)
end

local function button(id, b, label, focused, action, extra)
  local pressed = focused or A.pressed == id
  ui.button(b, label, pressed, 16)
  local h = {id = id, x = b.x, y = b.y, w = b.w, h = b.h, action = action}
  for k, v in pairs(extra or {}) do h[k] = v end
  add_hit(h)
end

local LIST_Y, ROW_H, GAP = 124, 52, 4
local PITCH = ROW_H + GAP

local function draw_row(n, y, focused)
  ui.card(M_X, y, W - 2 * M_X, ROW_H, focused and C.raised or C.card)
  if focused then ui.shape(M_X, y, 4, ROW_H, 2, C.accent) end
  if n.other then
    ui.text("Other network", M_X + 20, y + 15, 18, C.sub)
    return
  end
  local right = W - M_X - 20
  bars(right - 22, y + 18, n.signal)
  local icons = right - 22
  if n.secure then
    lock(right - 44, y + 17, C.dim)
    icons = right - 44
  end
  if n.active then
    ui.text("Connected", icons - 16 - 96, y + 17, 14, C.green, "right", 96)
    icons = icons - 16 - ui.font(14):getWidth("Connected")
  end
  local name_w = icons - 16 - (M_X + 20)
  ui.text(ui.fit(ui.font(18, true), n.ssid, name_w), M_X + 20, y + 15, 18, C.text, nil, nil, true)
end

-- Rows that are partly outside the list (only while a drag scrolls it) are drawn through a canvas so they can fade.
local row_canvas
local function draw_row_faded(n, y, focused, alpha)
  row_canvas = row_canvas or lg.newCanvas(W, ROW_H)
  local sx, sy, sw, sh = lg.getScissor()
  lg.setScissor()
  lg.setCanvas(row_canvas)
  lg.clear(0, 0, 0, 0)
  draw_row(n, 0, focused)
  lg.setCanvas()
  lg.setScissor(sx, sy, sw, sh)
  lg.setBlendMode("alpha", "premultiplied")
  lg.setColor(alpha, alpha, alpha, alpha)
  lg.draw(row_canvas, 0, y)
  lg.setBlendMode("alpha")
end

local function draw_wifi()
  header("Connect to Wi-Fi", "Steam is downloaded once, the first time DuoDeck starts.")
  button("refresh", {x = W - M_X - 104, y = 40, w = 104, h = 36}, A.scanning and "Scanning" or "Refresh", false,
    "refresh")
  local list = rows()
  local top = LIST_Y
  if A.banner then
    ui.text(A.banner, M_X, top, 15, C.amber, "left", W - 2 * M_X)
    top = top + 26
  end
  if not A.networks then
    spinner(W / 2, 270, 16)
    ui.text("Looking for networks", 0, 300, 16, C.dim, "center", W)
  else
    local view = FOOT - 12 - top
    -- Only whole rows: at rest the list scrolls by rows and follows the focus.
    local fit = math.max(1, math.floor((view + GAP) / PITCH))
    local last = math.max(0, #list - fit)
    if drag then
      A.scroll = math.max(0, math.min(A.scroll, last * PITCH))
    else
      local first = math.max(0, math.min(last, math.floor(A.scroll / PITCH + 0.5)))
      if A.follow ~= false then
        if A.sel - 1 < first then first = A.sel - 1 end
        if A.sel > first + fit then first = A.sel - fit end
      else
        A.sel = math.max(first + 1, math.min(first + fit, A.sel))
        A.follow = true
      end
      A.scroll = first * PITCH
    end
    lg.setScissor(0, top, W, view)
    for i, n in ipairs(list) do
      local y = top + (i - 1) * PITCH - A.scroll
      local shown = math.max(0, math.min(y + ROW_H, top + view) - math.max(y, top)) / ROW_H
      local focused = i == A.sel
      if shown >= 1 then
        draw_row(n, y, focused)
        add_hit({x = M_X, y = y, w = W - 2 * M_X, h = ROW_H, row = i})
      elseif shown > 0 and drag then
        draw_row_faded(n, y, focused, shown * shown)
      end
    end
    lg.setScissor()
    if #list > fit then
      local track = fit * PITCH - GAP
      local thumb = math.max(24, track * fit / #list)
      local tx = W - M_X / 2 - 2
      ui.shape(tx, top, 4, track, 2, C.track)
      ui.shape(tx, top + (track - thumb) * A.scroll / (last * PITCH), 4, thumb, 2, C.sub)
    end
    if #list == 1 then
      ui.text("No networks found. A USB Ethernet adapter also works.", M_X, top + ROW_H + 16, 15, C.dim, "left",
        W - 2 * M_X)
    end
  end
  footer({{"Y", "Refresh", "refresh"}, {"A", "Connect", "accept"}})
end

local KB_Y, KB_H = 214, 222

local function draw_text()
  local ssid_page = A.mode == "ssid"
  header(ssid_page and "Other network" or A.target.ssid,
    ssid_page and "Enter the network's name." or "Enter the Wi-Fi password.")
  -- field
  local fx, fy, fw, fh = M_X, 116, 384, 46
  ui.shape(fx, fy, fw, fh, ui.radius, {0.0, 0.0, 0.0, 0.35})
  ui.set(C.accent)
  lg.setLineWidth(2)
  lg.rectangle("line", fx + 1, fy + 1, fw - 2, fh - 2, ui.radius, ui.radius)
  local shown = A.field
  if not ssid_page and not A.show then shown = string.rep("•", require("utf8").len(A.field) or #A.field) end
  local font = ui.font(20)
  while font:getWidth(shown) > fw - 32 and #shown > 0 do shown = shown:sub(2) end
  ui.text(shown, fx + 14, fy + 11, 20, C.text)
  if math.floor(A.t * 2) % 2 == 0 then
    ui.shape(fx + 15 + font:getWidth(shown), fy + 11, 2, 24, 0, C.accent)
  end
  local top_focus = A.kb.on_top
  if not ssid_page then
    button("show", {x = 424, y = fy, w = 80, h = fh}, A.show and "Hide" or "Show", top_focus and A.top == 1, "show",
      {top = 1})
  end
  button("submit", {x = 512, y = fy, w = W - M_X - 512, h = fh}, ssid_page and "Next" or "Connect",
    top_focus and (A.top == 2 or ssid_page), "submit", {top = 2})
  if A.error then ui.text(A.error, M_X, 172, 15, C.amber, "left", W - 2 * M_X) end
  -- keyboard
  local rects = A.kb:layout(M_X, KB_Y, W - 2 * M_X, KB_H, 6)
  local focus = not top_focus and A.kb:focused()
  for _, r in ipairs(rects) do
    local k = r.key
    local active = (k.id == "shift" and A.kb.layer == "ABC") or (k.id == "sym" and A.kb.layer == "sym")
    local flash = A.kb.row == r.row and A.kb.col == r.col and A.pressed_at and A.t - A.pressed_at < 0.12
    local focused = k == focus or flash
    local fill = focused and C.text or (active and C.accent) or (k.id and C.raised) or C.card
    ui.shape(r.x, r.y, r.w, r.h, ui.radius_button, fill)
    local size = k.id and 14 or 20
    local color = focused and C.card or (k.disabled and C.note or C.text)
    local f = ui.font(size, k.id ~= nil)
    lg.setFont(f)
    ui.set(color)
    lg.print(k.label, math.floor(r.x + (r.w - f:getWidth(k.label)) / 2 + 0.5),
      math.floor(r.y + (r.h - f:getHeight()) / 2 + 0.5))
    add_hit({x = r.x, y = r.y, w = r.w, h = r.h, key = k, rect = r})
  end
  footer({{"X", "Shift", "shift"}, {"B", A.field == "" and "Cancel" or "Delete", "back"}, {"A", "Type", "accept"}})
end

local function draw_wait(title, sub)
  header(title, sub)
  spinner(W / 2, 260, 20)
end

local function draw_install()
  header("Downloading Steam", "Valve's Steam client, downloaded once from Steam's servers. This takes a few minutes.")
  local p = A.progress
  local frac = p.total > 0 and p.done / p.total or 0
  ui.card(M_X, 170, W - 2 * M_X, 132)
  ui.label("Progress", M_X + 20, 190)
  ui.text(string.format("%d %%", math.floor(frac * 100)), M_X + 20, 190, 13, C.sub, "right", W - 2 * M_X - 40, true)
  ui.bar(M_X + 20, 222, W - 2 * M_X - 40, 6, frac)
  local amount = p.total > 0 and (ui.bytes(p.done) .. " of " .. ui.bytes(p.total)) or "Starting the download"
  ui.text(amount, M_X + 20, 244, 16, C.text)
  if p.part then ui.text(ui.fit(ui.font(14), p.part, W - 2 * M_X - 40), M_X + 20, 270, 14, C.dim) end
  ui.text("Keep DuoDeck charged and switched on. Steam starts by itself when this is done.", M_X, 330, 15, C.body,
    "left", W - 2 * M_X)
end

local function draw_failed()
  header(A.failure.text, "Check the Wi-Fi connection and try again.")
  if A.failure.detail ~= "" then
    ui.text(ui.fit(ui.font(14), A.failure.detail, W - 2 * M_X), M_X, 124, 14, C.dim)
  end
  button("retry", {x = M_X, y = 170, w = 180, h = 44}, "Try again", A.fail_sel == 1, "accept", {fail = 1})
  button("wifi", {x = M_X + 192, y = 170, w = 180, h = 44}, "Wi-Fi", A.fail_sel == 2, "accept", {fail = 2})
  footer({{"A", "Select", "accept"}})
end

-- LÖVE ---------------------------------------------------------------------------------------------------------------

function A.load()
  io.stdout:setvbuf("line")
  love.mouse.setVisible(false)
  love.keyboard.setKeyRepeat(true)
  thread("cmd")
  thread("install")
  check()
end

local last_poll, last_online = 0, 0
function A.update(dt)
  A.t = A.t + dt
  for _, j in pairs(jobs) do
    local err = j.thread:getError()
    if err then error(err) end
    while true do
      local r = j.res:pop()
      if not r then break end
      on_result(r)
    end
  end
  if held then
    held_t = held_t + dt
    while held_t >= 0.08 do
      held_t = held_t - 0.08
      A.action(held)
    end
  end
  if A.page == "install" and A.t - last_poll > 0.5 then
    last_poll = A.t
    poll_progress()
  end
  -- An Ethernet adapter plugged in, or wifi.txt imported, while the list is up.
  if A.page == "wifi" and A.t - last_online > 5 then
    last_online = A.t
    run("cmd", "online", net.online_cmd)
    if A.networks and #A.networks == 0 and not A.scanning then scan() end
  end
  if A.page == "done" and A.t - A.done_at > 1 then love.event.quit(0) end
end

function A.draw()
  hits = {}
  lg.clear(C.bg[1], C.bg[2], C.bg[3])
  local p = A.page
  if p == "check" then
    draw_wait(A.after_connect and ("Connected to " .. A.after_connect) or "Checking the connection",
      "Looking for Steam's servers.")
  elseif p == "wifi" then draw_wifi()
  elseif p == "text" then draw_text()
  elseif p == "connecting" then draw_wait("Connecting", "Connecting to " .. (A.target.ssid or "the network") .. ".")
  elseif p == "install" then draw_install()
  elseif p == "done" then draw_wait("Starting Steam", "Steam is installed.")
  elseif p == "failed" then draw_failed()
  end
end

function A.quit()
  for _, j in pairs(jobs) do j.req:push({}) end
end

return A
