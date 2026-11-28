-- SPDX-License-Identifier: GPL-3.0-or-later
-- Steam's own gamepad UI sounds, for the same actions Steam plays them for (steamui/sp.js: the gamepad slider, toggle,
-- button and tab code). The files are read from the Steam install on first use and never copied; without them nothing
-- plays. The caller decides whether sounds are on (Steam's "Enable UI sounds", mute).
-- OpenAL is driven directly instead of through love.audio, whose pool thread wakes every 5 ms for good. The device is
-- opened on the first sound and paused when nothing has played for a while, which stops its PipeWire stream.
local ffi = require("ffi")

ffi.cdef([[
void *alcOpenDevice(const char *name);
void *alcCreateContext(void *device, const int *attrs);
char alcMakeContextCurrent(void *context);
void alcDevicePauseSOFT(void *device);
void alcDeviceResumeSOFT(void *device);
void alGenBuffers(int n, unsigned int *buffers);
void alBufferData(unsigned int buffer, int format, const void *data, int size, int freq);
void alGenSources(int n, unsigned int *sources);
void alSourcei(unsigned int source, int param, int value);
void alGetSourcei(unsigned int source, int param, int *value);
void alSourcePlay(unsigned int source);
void alSourceStop(unsigned int source);
int alGetError(void);
]])

local AL_BUFFER, AL_SOURCE_STATE, AL_PLAYING = 0x1009, 0x1010, 0x1012
local FORMATS = {[1] = {[8] = 0x1100, [16] = 0x1101}, [2] = {[8] = 0x1102, [16] = 0x1103}}

local M = {}

M.files = {
  slider_up = "deck_ui_slider_up.wav",
  slider_down = "deck_ui_slider_down.wav",
  volume = "deck_ui_volume.wav",
  toggle_on = "deck_ui_switch_toggle_on.wav",
  toggle_off = "deck_ui_switch_toggle_off.wav",
  activate = "deck_ui_default_activation.wav",
  tab = "deck_ui_tab_transition_01.wav",
  failed = "deck_ui_bumper_end_02.wav",
}

-- Steam drops a UI sound asked for within 50 ms of the last one played.
local MIN_GAP = 0.05
local IDLE_PAUSE = 3

local al, device, source, state = nil, nil, nil, "new"
local buffers, last, paused = {}, -1e9, false
local value = ffi.new("int[1]")
local id = ffi.new("unsigned int[1]")

local function open()
  if state ~= "new" then return state == "ok" end
  state = "failed"
  local ok, lib = pcall(ffi.load, "openal")
  if not ok then
    ok, lib = pcall(ffi.load, "libopenal.so.1")
    if not ok then return false end
  end
  al = lib
  device = al.alcOpenDevice(nil)
  if device == nil then return false end
  local ctx = al.alcCreateContext(device, nil)
  if ctx == nil or al.alcMakeContextCurrent(ctx) == 0 then return false end
  al.alGenSources(1, id)
  if al.alGetError() ~= 0 then return false end
  source = id[0]
  state = "ok"
  return true
end

local function buffer(name, root)
  if buffers[name] ~= nil then return buffers[name] end
  buffers[name] = false
  local f = M.files[name] and io.open(root .. "/steamui/sounds/" .. M.files[name], "rb")
  if not f then return false end
  local bytes = f:read(4 * 2 ^ 20)
  f:close()
  local ok, sd = pcall(function()
    require("love.sound")
    return love.sound.newSoundData(love.filesystem.newFileData(bytes, M.files[name]))
  end)
  local format = ok and FORMATS[sd:getChannelCount()] and FORMATS[sd:getChannelCount()][sd:getBitDepth()]
  if not format then return false end
  al.alGenBuffers(1, id)
  al.alBufferData(id[0], format, sd:getFFIPointer(), sd:getSize(), sd:getSampleRate())
  if al.alGetError() ~= 0 then return false end
  buffers[name] = id[0]
  return id[0]
end

local function playing()
  if not source then return false end
  al.alGetSourcei(source, AL_SOURCE_STATE, value)
  return value[0] == AL_PLAYING
end

-- Plays the named sound from the Steam install at root; returns true if it started.
function M.play(name, root, now)
  if now - last < MIN_GAP or not open() then return false end
  local b = buffer(name, root)
  if not b then return false end
  if paused then
    al.alcDeviceResumeSOFT(device)
    paused = false
  end
  al.alSourceStop(source)
  al.alSourcei(source, AL_BUFFER, b)
  al.alSourcePlay(source)
  last = now
  return true
end

function M.update(now)
  if state == "ok" and not paused and now - last > IDLE_PAUSE and not playing() then
    al.alcDevicePauseSOFT(device)
    paused = true
  end
end

return M
