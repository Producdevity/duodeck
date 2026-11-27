-- SPDX-License-Identifier: GPL-3.0-or-later
-- Run as `luajit fps.lua <msqid>`: prints "<pid> <app_ns>" for every frame message in gamescope's mangoapp queue
-- (struct mangoapp_msg_v1, gamescope 3.17.0 src/mangoapp.cpp), or "gone" when the queue is removed. Only type 1, the
-- frame stream, is read; type 2 carries mangohudctl's control messages for gamescope.
-- The read blocks: the kernel hands each message to the receiver that has waited longest, so this takes about half of
-- the messages from mangoapp and a polling read gets none. Run it only while the overlay is hidden, and stop it with a signal.
local ffi = require("ffi")
ffi.cdef([[
typedef struct { long mtype; uint8_t text[512]; } dd_msg;
typedef struct __attribute__((packed)) {
  uint32_t version, pid;
  uint64_t app_ns;
  uint8_t fsr, sharpness;
  uint64_t visible_ns, latency_ns;
  uint32_t width, height;
  uint16_t refresh;
} dd_body;
long msgrcv(int msqid, void *msgp, size_t msgsz, long msgtyp, int msgflg);
]])

local MSG_NOERROR, EINTR = 4096, 4
local qid = tonumber(arg[1])
local msg = ffi.new("dd_msg")
local size = ffi.sizeof("dd_body")
io.stdout:setvbuf("line")

while true do
  local n = tonumber(ffi.C.msgrcv(qid, msg, 512, 1, MSG_NOERROR))
  if n >= size then
    local body = ffi.cast("dd_body *", msg.text)
    if body.version == 1 then
      io.stdout:write(string.format("%d %.0f\n", tonumber(body.pid), tonumber(body.app_ns)))
    end
  elseif n < 0 and ffi.errno() ~= EINTR then
    io.stdout:write("gone\n")
    return
  end
end
