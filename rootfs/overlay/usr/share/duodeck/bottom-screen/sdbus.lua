-- SPDX-License-Identifier: GPL-3.0-or-later
-- A non-blocking system bus connection over libsystemd's sd-bus: calls are sent without waiting, and replies and
-- matched signals come back from process(), so the draw loop never waits on the bus.
local ffi = require("ffi")

ffi.cdef([[
typedef struct sd_bus sd_bus;
typedef struct sd_bus_message sd_bus_message;
typedef struct sd_bus_slot sd_bus_slot;
typedef struct { const char *name; const char *message; int _need_free; } sd_bus_error;
int sd_bus_open_system(sd_bus **bus);
sd_bus *sd_bus_flush_close_unref(sd_bus *bus);
int sd_bus_add_match_async(sd_bus *bus, sd_bus_slot **slot, const char *match, void *callback, void *install_callback, void *userdata);
int sd_bus_process(sd_bus *bus, sd_bus_message **r);
sd_bus_message *sd_bus_message_unref(sd_bus_message *m);
int sd_bus_message_new_method_call(sd_bus *bus, sd_bus_message **m, const char *destination, const char *path, const char *interface, const char *member);
int sd_bus_message_append(sd_bus_message *m, const char *types, ...);
int sd_bus_send(sd_bus *bus, sd_bus_message *m, uint64_t *cookie);
int sd_bus_message_get_type(sd_bus_message *m, uint8_t *type);
int sd_bus_message_get_reply_cookie(sd_bus_message *m, uint64_t *cookie);
const char *sd_bus_message_get_interface(sd_bus_message *m);
const char *sd_bus_message_get_member(sd_bus_message *m);
const sd_bus_error *sd_bus_message_get_error(sd_bus_message *m);
int sd_bus_message_read(sd_bus_message *m, const char *types, ...);
]])

local ok, lib = pcall(ffi.load, "libsystemd.so.0")

local M = {}
M.REPLY, M.ERROR, M.SIGNAL = 2, 3, 4

local Bus = {}
Bus.__index = Bus

local busp = ffi.new("sd_bus *[1]")
local msgp = ffi.new("sd_bus_message *[1]")
local cookiep = ffi.new("uint64_t[1]")
local typep = ffi.new("uint8_t[1]")

local function str(p)
  return p ~= nil and ffi.string(p) or nil
end

-- A message as process() hands it over: valid only during the handler.
local Message = {}
Message.__index = Message

function Message:read_string()
  local s = ffi.new("const char *[1]")
  if lib.sd_bus_message_read(self.m, "s", s) < 0 then return nil end
  return str(s[0])
end

function Message:read_three_strings()
  local s = ffi.new("const char *[3]")
  if lib.sd_bus_message_read(self.m, "sss", s, s + 1, s + 2) < 0 then return nil end
  return str(s[0]), str(s[1]), str(s[2])
end

function Message:read_string_double()
  local s, d = ffi.new("const char *[1]"), ffi.new("double[1]")
  if lib.sd_bus_message_read(self.m, "sd", s, d) < 0 then return nil end
  return str(s[0]), d[0]
end

function M.open()
  if not ok then return nil, "libsystemd not found" end
  local r = lib.sd_bus_open_system(busp)
  if r < 0 then return nil, "system bus: error " .. -r end
  return setmetatable({bus = busp[0]}, Bus)
end

function Bus:match(rule)
  return lib.sd_bus_add_match_async(self.bus, nil, rule, nil, nil, nil) >= 0
end

-- Sends a method call; returns its cookie, to find its reply in process(). `args` alternates sd-bus types and values.
function Bus:call(dest, path, iface, member, types, ...)
  if lib.sd_bus_message_new_method_call(self.bus, msgp, dest, path, iface, member) < 0 then return nil end
  local m = msgp[0]
  local r = types and lib.sd_bus_message_append(m, types, ...) or 0
  if r >= 0 then r = lib.sd_bus_send(self.bus, m, cookiep) end
  lib.sd_bus_message_unref(m)
  if r < 0 then return nil end
  return tonumber(cookiep[0])
end

-- Hands each waiting reply and matched signal to handler(kind, msg, info): kind is M.REPLY, M.ERROR or M.SIGNAL;
-- info is the reply's cookie, the error's {cookie, name, message}, or the signal's interface and member. False when
-- the connection is lost.
function Bus:process(handler)
  while true do
    msgp[0] = nil
    local r = lib.sd_bus_process(self.bus, msgp)
    if r < 0 then return false end
    local m = msgp[0]
    if m ~= nil then
      lib.sd_bus_message_get_type(m, typep)
      local kind = typep[0]
      local msg = setmetatable({m = m}, Message)
      if kind == M.SIGNAL then
        handler(kind, msg, str(lib.sd_bus_message_get_interface(m)), str(lib.sd_bus_message_get_member(m)))
      elseif kind == M.REPLY or kind == M.ERROR then
        lib.sd_bus_message_get_reply_cookie(m, cookiep)
        local cookie = tonumber(cookiep[0])
        if kind == M.ERROR then
          local e = lib.sd_bus_message_get_error(m)
          handler(kind, msg, cookie, e ~= nil and str(e.name) or "", e ~= nil and str(e.message) or "")
        else
          handler(kind, msg, cookie)
        end
      end
      lib.sd_bus_message_unref(m)
    end
    if r == 0 then return true end
  end
end

-- Sends what is queued, then closes.
function Bus:close()
  if self.bus ~= nil then lib.sd_bus_flush_close_unref(self.bus) end
  self.bus = nil
end

return M
