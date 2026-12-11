-- SPDX-License-Identifier: GPL-3.0-or-later
-- The DuoDeck page: one scrolling list of settings that belong to DuoDeck itself. It is built from sections, each a
-- function that appends rows to a layout; a new group of settings is one more function in `sections`.
-- layout(S) returns the rows in content coordinates (y from 0, the page's 416 px viewport scrolls over them) and the
-- touch targets in tab order; main.lua and dd.lua use the same layout for drawing, touches and the D-pad.
local ui = require("ui")
local keyboard = require("keyboard")
local lg = love.graphics
local c = ui.color

local M = {}

M.view_h = 416
local MARGIN, W = 16, 608

local function fmt_version(e, v)
  if v == "builtin" then return e.builtin and e.builtin.upstream_version and (e.builtin.upstream_version .. " built in") or "built in" end
  return v
end

local function in_use(e)
  if not e.current then return "not installed" end
  if e.current == "builtin" then return (e.current_version or "?") .. " (built in)" end
  return e.current_version or e.current
end

local function rollback_text(e)
  if not e.previous then return nil end
  if e.previous == "builtin" then return (e.builtin and e.builtin.upstream_version or "?") .. " (built in)" end
  for _, b in ipairs(e.installed or {}) do
    if b.version == e.previous then return b.upstream_version or e.previous end
  end
  return e.previous
end

-- Rows are {kind=, id=, y=, h=, ...}; targets are {id=, x=, y=, w=, h=, enabled=, row=} inside them.
function M.job_phase(phase)
  return phase == "build" and "Building" or phase == "download" and "Downloading" or phase == "unpack" and "Unpacking" or (phase and (phase:sub(1, 1):upper() .. phase:sub(2)) or "Working")
end

local function job_line(j)
  local pct = j.total and j.total > 0 and math.floor(100 * j.done / j.total) or nil
  return M.job_phase(j.phase) .. (pct and (" " .. pct .. " %") or "...") .. (j.elapsed and j.elapsed >= 60 and ("   " .. ui.duration(j.elapsed)) or ""), pct and pct / 100 or nil
end

local function emulators(S, L, y)
  local d = S.dd
  L.rows[#L.rows + 1] = {kind = "label", text = "EMULATORS", x = MARGIN, y = y}
  local btn = {id = "check", label = d.checking and "Checking..." or "Check for updates", x = 624 - 188, y = y - 12, w = 188, h = 40, enabled = not d.checking}
  L.rows[#L.rows + 1] = {kind = "button", b = btn}
  L.targets[#L.targets + 1] = btn
  if d.emu and d.emu.free_bytes then
    L.rows[#L.rows + 1] = {kind = "text", text = ui.bytes(d.emu.free_bytes) .. " free", x = 0, y = y + 1, w = 624 - 188 - 12, align = "right"}
  end
  y = y + 36
  if not d.emu then
    local msg = d.emu_error or "Reading the emulators..."
    L.rows[#L.rows + 1] = {kind = "message", text = msg, error = d.emu_error ~= nil, x = MARGIN, y = y, w = W, h = 72}
    return y + 80
  end
  for _, e in ipairs(d.emu.list) do
    local job = d.jobs[e.emulator]
    local has_channel = e.updatable and e.channels and #e.channels > 1
    local card = {kind = "emulator", e = e, job = job, x = MARGIN, y = y, w = W, h = e.updatable and (has_channel and 180 or 128) or 76}
    L.rows[#L.rows + 1] = card
    if e.updatable then
      local busy = job and job.state == "running" or d.busy[e.emulator]
      local by = y + 74
      if job and job.state == "running" then
        local b = {id = "cancel:" .. e.emulator, label = "Cancel", x = MARGIN + 16 + 392, y = by, w = 184, h = 44, enabled = true}
        card.cancel = b
        L.targets[#L.targets + 1] = b
      else
        local newer = e.latest and e.latest.newer
        local label, on = "Up to date", false
        if not e.current then
          label, on = "Install " .. (e.latest and e.latest.version or ""), e.latest ~= nil
        elseif newer then
          label, on = "Update to " .. e.latest.version, true
        end
        local up = {id = "update:" .. e.emulator, label = label, x = MARGIN + 16, y = by, w = 284, h = 44, enabled = on and not busy, primary = on and not busy}
        local rb = rollback_text(e)
        local back = {id = "rollback:" .. e.emulator, label = rb and ("Roll back to " .. rb) or "No rollback build", x = MARGIN + 16 + 292, y = by, w = 284, h = 44, enabled = rb ~= nil and not busy}
        card.up, card.back = up, back
        L.targets[#L.targets + 1] = up
        L.targets[#L.targets + 1] = back
      end
      if has_channel then
        local busy = job and job.state == "running" or d.busy[e.emulator]
        local ch = {id = "channel:" .. e.emulator, label = "Channel: " .. (e.channel == "nightly" and "Nightly" or "Stable") .. ", tap to switch",
                    x = MARGIN + 16, y = y + 128, w = W - 32, h = 44, enabled = not busy}
        card.channel = ch
        L.targets[#L.targets + 1] = ch
      end
      local tg = {id = "auto:" .. e.emulator, x = MARGIN + W - 16 - 56, y = y + 12, w = 56, h = 32, enabled = true, hit = {x = MARGIN + W - 200, y = y, w = 200, h = 56}}
      card.toggle = tg
      L.targets[#L.targets + 1] = tg
    end
    y = y + card.h + 8
  end
  return y
end

local function update_busy(u)
  return u.state == "checking" or u.state == "downloading" or u.state == "preparing"
end

local function update_line(u)
  local st, v = u.state, u.latest and u.latest.version or "?"
  local ok = st == "idle" or st == "uptodate" or st == "available"
  if ok and u.result then
    local what, ver = u.result:match("^(%a+) (.+)$")
    if what == "rolledback" then return ver .. " did not start, so " .. (u.current or "the version before it") .. " was put back", c.red end
    if what == "installed" and ver == u.current then return "Updated to " .. ver, c.green end
  end
  if st == "checking" then return "Looking for a new version...", c.dim end
  if st == "uptodate" then return "Up to date", c.sub end
  if st == "available" then
    local size = u.latest.size and u.latest.size > 0 and (", " .. ui.bytes(u.latest.size)) or ""
    return v .. (u.latest.prerelease and " (pre-release)" or "") .. " is available" .. size, c.green
  end
  if st == "downloading" then
    local pct = u.total and u.total > 0 and math.floor(100 * (u.done or 0) / u.total) or nil
    return "Downloading " .. v .. (pct and ("  " .. pct .. " %") or "..."), c.text
  end
  if st == "preparing" then return "Preparing " .. v .. "...", c.text end
  if st == "staged" then return v .. " is ready and installs when DuoDeck restarts", c.green end
  if st == "error" or st == "unsupported" then return u.error or "Could not check for updates", st == "error" and c.red or c.dim end
  if st == "idle" then return "Not checked yet", c.dim end
  return "Reading...", c.dim
end

local function duodeck(S, L, y)
  local d = S.dd
  local u = d.upd or {state = "unknown"}
  local busy, known = update_busy(u), d.upd ~= nil and u.state ~= "unsupported"
  L.rows[#L.rows + 1] = {kind = "label", text = "DUODECK", x = MARGIN, y = y}
  local chk = {id = "upd:check", label = u.state == "checking" and "Checking..." or "Check for updates", x = 624 - 188, y = y - 12, w = 188, h = 40,
               enabled = known and not busy and u.state ~= "staged"}
  L.rows[#L.rows + 1] = {kind = "button", b = chk}
  L.targets[#L.targets + 1] = chk
  y = y + 36
  local card = {kind = "update", u = u, x = MARGIN, y = y, w = W, h = 136}
  L.rows[#L.rows + 1] = card
  local function button(id, label, x, on, primary)
    local b = {id = id, label = label, x = x, y = y + 76, w = 284, h = 44, enabled = on, primary = primary}
    L.targets[#L.targets + 1] = b
    return b
  end
  local left, right = MARGIN + 16, MARGIN + 16 + 292
  if busy and u.state ~= "checking" then
    card.a = button("upd:cancel", "Cancel", right, true)
  elseif u.state == "staged" then
    card.a = button("upd:restart", d.upd_confirm and "Press again to restart" or "Restart and install", left, true, true)
    card.b = button("upd:cancel", "Cancel", right, true)
  else
    local newer = (u.state == "available" or u.state == "error") and u.latest and u.latest.version ~= u.current
    card.a = button("upd:download", newer and ("Update to " .. u.latest.version) or "Update", left, newer == true, newer == true)
  end
  card.toggle = {id = "upd:channel", x = MARGIN + W - 16 - 56, y = y + 12, w = 56, h = 32, enabled = known and not busy and u.state ~= "staged",
                 hit = {x = MARGIN + W - 220, y = y, w = 220, h = 56}}
  L.targets[#L.targets + 1] = card.toggle
  y = y + card.h + 8
  L.rows[#L.rows + 1] = {kind = "note", x = MARGIN, y = y, w = W,
                         text = "Pre-releases are test versions published before a full release. An update replaces only the system; games, saves and Steam stay. If a new version fails to start three times, the one before it comes back."}
  return y + 84
end

M.art_fields = {
  {key = "SteamGridDBKey", name = "SteamGridDB API key", secret = true, has = "steamgriddbkey", hint = "Paste or type the key"},
  {key = "ScreenScraperUser", name = "ScreenScraper user", has = "screenscraperuser", hint = "Your ScreenScraper login"},
  {key = "ScreenScraperPass", name = "ScreenScraper password", secret = true, has = "screenscraperpass", hint = "Your ScreenScraper password"},
}

local function art_summary(a)
  if not a then return "Reading the artwork settings..." end
  local parts = {}
  for _, s in ipairs({{"steamgriddb", "SteamGridDB"}, {"screenscraper", "ScreenScraper"}, {"steam", "Steam store"}}) do
    local state = a.last and a.last[s[1]]
    local word = a.sources[s[1]] and ((state == "rejected" or state == "quota" or state == "offline") and state or "on") or "off"
    parts[#parts + 1] = s[2] .. " " .. word
  end
  return table.concat(parts, "  -  ") .. (a.games and a.games > 0 and ("  -  " .. a.games .. " games") or "")
end

local function artwork(S, L, y)
  local d = S.dd
  L.rows[#L.rows + 1] = {kind = "label", text = "ARTWORK FROM THE WEB", x = MARGIN, y = y}
  y = y + 28
  L.rows[#L.rows + 1] = {kind = "note", text = art_summary(d.art), x = MARGIN, y = y, w = W}
  y = y + 24
  for _, f in ipairs(M.art_fields) do
    local known = d.art ~= nil and d.art.has ~= nil
    local row = {kind = "field", f = f, known = known, set = known and d.art.has[f.has] == true, x = MARGIN, y = y, w = W, h = 60}
    L.rows[#L.rows + 1] = row
    L.targets[#L.targets + 1] = {id = "field:" .. f.key, x = row.x, y = y, w = W, h = 60, enabled = d.art ~= nil}
    y = y + 68
  end
  local fetch = {id = "fetch", label = d.fetching and "Started" or "Fetch artwork now", x = MARGIN, y = y, w = W, h = 48, enabled = d.art ~= nil and not d.fetching}
  L.rows[#L.rows + 1] = {kind = "button", b = fetch}
  L.targets[#L.targets + 1] = fetch
  y = y + 56
  local note = "Keys and logins stay in this device's artwork.conf. Steam shows new artwork after its next start."
  if d.art and d.art.screenscraper_in_build == false then
    note = "ScreenScraper is not available in this build of DuoDeck. " .. note
  end
  L.rows[#L.rows + 1] = {kind = "note", text = note, x = MARGIN, y = y, w = W}
  return y + 60
end

local function build_state(b)
  if b.builtin then return "Comes with " .. (b.kind == "proton" and not b.version:find("duodeck") and "Steam" or "DuoDeck") end
  local size = b.size and b.size > 0 and ui.bytes(b.size) or nil
  if b.removable then return "Installed" .. (size and (", " .. size) or "") end
  local tested = b.channel == "nightly" and "development build" or b.verdict and b.verdict.result == "works" and "tested" or nil
  return (size or "") .. (size and tested and ", " or "") .. (tested or "")
end

local function components(S, L, y)
  local d = S.dd
  y = y + 16
  L.rows[#L.rows + 1] = {kind = "label", text = "PROTON, DIRECT3D, FEX AND GPU DRIVERS", x = MARGIN, y = y}
  y = y + 28
  local note = "Every installed build is an entry in Steam: a Windows game's Properties > Compatibility."
  if d.comp and d.comp.restart then note = "Restart Steam to see the new builds under a game's Properties > Compatibility." end
  L.rows[#L.rows + 1] = {kind = "note", text = note, x = MARGIN, y = y, w = W}
  y = y + 28
  if not d.comp then
    L.rows[#L.rows + 1] = {kind = "message", text = d.comp_error or "Reading the components...", error = d.comp_error ~= nil, x = MARGIN, y = y, w = W, h = 72}
    return y + 88
  end
  for _, k in ipairs(d.comp.kinds) do
    local open = d.comp_open[k.kind]
    local count = 0
    for _, b in ipairs(k.installed) do
      if not b.stock then count = count + 1 end
    end
    local newer = {}
    for _, v in ipairs(k.updates or {}) do newer[v] = true end
    local more = #(k.updates or {}) > 0 and #k.updates .. (#k.updates == 1 and " update" or " updates") or (#k.builds - #k.installed) .. " available"
    local head = {id = "kind:" .. k.kind, x = MARGIN, y = y, w = W, h = 56, enabled = true}
    L.rows[#L.rows + 1] = {kind = "comp_kind", id = head.id, name = k.name, open = open, x = MARGIN, y = y, w = W, h = 56,
                           info = count .. " installed, " .. (k.error and "offline" or more)}
    L.targets[#L.targets + 1] = head
    y = y + 64
    if open then
      local t = {id = "compauto:" .. k.kind, x = MARGIN + W - 16 - 56, y = y + 12, w = 56, h = 32, enabled = true, hit = {x = MARGIN + 16, y = y, w = W - 16, h = 56}}
      L.targets[#L.targets + 1] = t
      L.rows[#L.rows + 1] = {kind = "comp_auto", on = k.auto_update, toggle = t, x = MARGIN + 16, y = y, w = W - 16, h = 56}
      y = y + 64
    end
    for _, b in ipairs(open and k.builds or {}) do
      if not b.stock then
        local key = k.kind .. "/" .. b.version
        local row = {kind = "comp", name = b.name, state = build_state(b), job = d.comp_jobs[key], x = MARGIN + 16, y = y, w = W - 16, h = 56}
        local running = row.job and row.job.state == "running"
        if not b.builtin and not running then
          local busy = d.busy[key] or d.comp_running
          row.b = {id = (b.removable and "drop:" or "get:") .. key, label = b.removable and "Remove" or newer[b.version] and "Update" or "Install",
                   x = MARGIN + W - 16 - 120, y = y + 8, w = 120, h = 40, enabled = not busy}
          L.targets[#L.targets + 1] = row.b
        end
        L.rows[#L.rows + 1] = row
        y = y + 64
      end
    end
  end
  return y + 16
end

M.sections = {duodeck, emulators, components, artwork}

function M.layout(S)
  local L = {rows = {}, targets = {}}
  local y = 16
  for _, section in ipairs(M.sections) do y = section(S, L, y) end
  L.height = y + 8
    table.sort(L.targets, function(a, b)
    if a.y ~= b.y then return a.y < b.y end
    return a.x < b.x
  end)
  return L
end

function M.max_scroll(S)
  return math.max(0, M.layout(S).height - M.view_h)
end

-- The D-pad moves between targets: up and down to the nearest row above or below (the closest column), left and right
-- within the row. Returns the id to focus; with no current target, the first enabled one.
function M.neighbour(L, from, dir)
  local cur
  for _, t in ipairs(L.targets) do
    if t.id == from then cur = t end
  end
  local best, best_score
  for _, t in ipairs(L.targets) do
    if t.enabled and t ~= cur then
      local score
      if not cur then
        score = t.y * 1000 + t.x
      elseif dir == "left" or dir == "right" then
        local dx = dir == "right" and t.x - cur.x or cur.x - t.x
        if math.abs(t.y - cur.y) < 8 and dx > 0 then score = dx end
      else
        local dy = dir == "down" and t.y - cur.y or cur.y - t.y
        if dy >= 8 then score = dy * 1000 + math.abs(t.x - cur.x) end
      end
      if score and (not best_score or score < best_score) then best, best_score = t, score end
    end
  end
  return best and best.id
end

local function ring(t, pad)
  ui.set(c.accent)
  lg.setLineWidth(2)
  lg.rectangle("line", t.x - pad, t.y - pad, t.w + pad * 2, t.h + pad * 2, ui.radius + 2, ui.radius + 2)
  lg.setLineWidth(1)
end

local function draw_field(S, r, y0)
  local y = r.y - y0
  local pressed = S.pressed == "field:" .. r.f.key
  ui.shape(r.x, y, r.w, r.h, ui.radius, pressed and c.raised or c.card)
  ui.text(r.f.name, r.x + 16, y + 10, 18, c.text, nil, nil, true)
  local word = not r.known and "Checking..." or (r.set and "Set" or "Not set")
  ui.text(word, r.x + 16, y + 35, 14, r.known and r.set and c.green or c.dim)
  ui.text("Change", r.x + r.w - 116, y + 20, 16, c.accent, "right", 100, true)
end

local function shift(b, dy)
  return {x = b.x, y = b.y - dy, w = b.w, h = b.h}
end

local function draw_comp_kind(S, r, y0)
  local y = r.y - y0
  ui.shape(r.x, y, r.w, r.h, ui.radius, S.pressed == r.id and c.raised or c.card)
  ui.text(r.name, r.x + 16, y + 17, 18, c.text, nil, nil, true)
  ui.text(r.info, r.x + r.w - 316, y + 20, 14, c.dim, "right", 270)
  ui.set(c.sub)
  lg.setLineWidth(2)
  local cx, cy, up = r.x + r.w - 26, y + 28, r.open and 3 or -3
  lg.line(cx - 6, cy + up, cx, cy - up, cx + 6, cy + up)
  lg.setLineWidth(1)
end

local function draw_comp_auto(_, r, y0)
  local y = r.y - y0
  ui.shape(r.x, y, r.w, r.h, ui.radius, c.card)
  ui.text("Update installed builds automatically", r.x + 16, y + 8, 16, c.text, nil, nil, true)
  ui.text("Checked daily; older builds stay until you remove them", r.x + 16, y + 31, 14, c.dim)
  ui.toggle(r.toggle.x, r.toggle.y - y0, r.on, false)
end

local function draw_comp(S, r, y0)
  local y = r.y - y0
  ui.shape(r.x, y, r.w, r.h, ui.radius, c.card)
  ui.text(ui.fit(ui.font(16, true), r.name, 420), r.x + 16, y + 8, 16, c.text, nil, nil, true)
  local job = r.job
  if job and job.state == "running" then
    local line, frac = job_line(job)
    ui.text(line, r.x + 16, y + 31, 14, c.sub)
    ui.bar(r.x + r.w - 216, y + 25, 200, 6, frac or 0, c.accent)
  elseif job and job.state == "failed" and job.error then
    ui.text(ui.fit(ui.font(14), "Failed: " .. (job.error.message or "unknown error"), 420), r.x + 16, y + 31, 14, c.red)
  else
    ui.text(r.state, r.x + 16, y + 31, 14, c.dim)
  end
  if r.b then ui.button(shift(r.b, y0), r.b.label, S.pressed == r.b.id, 16, not r.b.enabled and "off") end
end

local function draw_emulator(S, r, y0)
  local e, y = r.e, r.y - y0
  ui.card(r.x, y, r.w, r.h)
  local nf = ui.font(20, true)
  ui.text(ui.fit(nf, e.name, 300), r.x + 16, y + 10, 20, c.text, nil, nil, true)
  if not e.updatable then
    ui.text("In use  " .. in_use(e), r.x + 16, y + 44, 14, c.dim)
    ui.text("Updated with DuoDeck", r.x + r.w - 316, y + 44, 14, c.dim, "right", 300)
    return
  end
  local job = r.job
  if job and job.state == "running" then
    local line, frac = job_line(job)
    ui.text(line, r.x + 16, y + 42, 14, c.text)
    ui.bar(r.x + 16, y + 64, r.w - 32, 6, frac or 0, c.accent)
    ui.text(ui.fit(ui.font(14), e.builds_from_source and "Source build at low priority. You can leave this page." or "You can leave this page.", 368), r.x + 16, y + 86, 14, c.dim)
    ui.button(shift(r.cancel, y0), "Cancel", S.pressed == r.cancel.id, 16)
  else
    local x = r.x + 16
    local function pair(label, value, col, w)
      ui.text(label, x, y + 44, 14, c.note)
      local lw = ui.font(14):getWidth(label) + 8
      ui.text(ui.fit(ui.font(14), value, w - lw), x + lw, y + 44, 14, col or c.sub)
      x = x + w
    end
    local err = r.job and r.job.state == "failed" and r.job.error
    if err then
      ui.text(ui.fit(ui.font(14), "Failed: " .. (err.message or "unknown error"), 520), r.x + 16, y + 44, 14, c.red)
    else
      pair("In use", in_use(e), c.text, 212)
      pair("Rollback", rollback_text(e) or "none", c.sub, 176)
      local newer = e.latest and e.latest.newer
      if newer then
        local size = e.latest.size and e.latest.size > 0 and (", " .. ui.bytes(e.latest.size)) or ""
        pair("Newer", e.latest.version .. size, c.green, 200)
      elseif e.latest then
        pair("Newest", e.latest.version, c.sub, 200)
      end
    end
    local up, back = r.up, r.back
    local dy = y0
    ui.button(shift(up, dy), up.label, S.pressed == up.id, 16, up.primary and "accent" or (not up.enabled and "off"))
    ui.button(shift(back, dy), back.label, S.pressed == back.id, 16, not back.enabled and "off")
  end
  if r.channel then
    ui.button(shift(r.channel, y0), r.channel.label, S.pressed == r.channel.id, 16, not r.channel.enabled and "off")
  end
    local t = r.toggle
  local on = S.dd.emu and e.auto_update
  ui.text("Auto-update", t.x - 96, y + 19, 14, c.dim, "right", 88)
  ui.toggle(t.x, y + 12, on, false)
end

local function draw_update(S, r, y0)
  local u, y = r.u, r.y - y0
  ui.card(r.x, y, r.w, r.h)
  ui.text("DuoDeck " .. (u.current or ""), r.x + 16, y + 10, 20, c.text, nil, nil, true)
  local line, col = update_line(u)
  ui.text(ui.fit(ui.font(14), line, r.w - 32), r.x + 16, y + 44, 14, col)
  if u.state == "downloading" then
    ui.bar(r.x + 16, y + 64, r.w - 32, 6, u.total and u.total > 0 and (u.done or 0) / u.total or 0, c.accent)
  end
  for _, b in ipairs({r.a, r.b}) do
    ui.button(shift(b, y0), b.label, S.pressed == b.id, 16, b.primary and "accent" or (not b.enabled and "off"))
  end
  local t = r.toggle
  ui.text("Pre-releases", t.x - 112, y + 19, 14, c.dim, "right", 104)
  ui.toggle(t.x, y + 12, u.channel == "prerelease", not t.enabled)
end

local draw_comp_row = {comp_kind = draw_comp_kind, comp_auto = draw_comp_auto, comp = draw_comp, update = draw_update}

function M.draw(S)
  local d = S.dd
  if keyboard.open then return keyboard.draw() end
  local L = M.layout(S)
  local y0 = d.scroll
  lg.setScissor(0, 0, 640, M.view_h)
  for _, r in ipairs(L.rows) do
    if r.kind == "label" then
      ui.label(r.text, r.x, r.y - y0, c.dim)
    elseif r.kind == "text" then
      ui.text(r.text, r.x, r.y - y0, 14, c.dim, r.align, r.w)
    elseif r.kind == "note" then
      lg.setFont(ui.font(14))
      ui.set(c.note)
      lg.printf(r.text, r.x, r.y - y0, r.w or W)
    elseif r.kind == "button" then
      local b = r.b
      local moved = {x = b.x, y = b.y - y0, w = b.w, h = b.h}
      ui.button(moved, b.label, S.pressed == b.id, 16, not b.enabled and "off")
    elseif r.kind == "message" then
      ui.card(r.x, r.y - y0, r.w, r.h)
      ui.text(r.text, r.x + 16, r.y - y0 + 26, 18, r.error and c.red or c.dim, nil, nil, true)
    elseif r.kind == "emulator" then
      if r.y - y0 < M.view_h and r.y - y0 + r.h > 0 then draw_emulator(S, r, y0) end
    elseif draw_comp_row[r.kind] then
      if r.y - y0 < M.view_h and r.y - y0 + r.h > 0 then draw_comp_row[r.kind](S, r, y0) end
    elseif r.kind == "field" then
      if r.y - y0 < M.view_h and r.y - y0 + r.h > 0 then draw_field(S, r, y0) end
    end
  end
  if d.focus then
    for _, t in ipairs(L.targets) do
      if t.id == d.focus then
        ring({x = t.x, y = t.y - y0, w = t.w, h = t.h}, 3)
      end
    end
  end
  lg.setScissor()
  if L.height > M.view_h then
    local track = M.view_h - 16
    local th = math.max(32, track * M.view_h / L.height)
    local ty = 8 + (track - th) * (y0 / (L.height - M.view_h))
    ui.shape(634, ty, 3, th, 1.5, c.raised)
  end
  if S.toast then
    local font = ui.font(16)
    local w = font:getWidth(S.toast.text) + 32
    ui.shape((640 - w) / 2, 368, w, 32, 16, c.raised)
    ui.text(S.toast.text, 0, 374, 16, c.text, "center", 640)
  end
end

return M
