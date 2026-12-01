# PortMaster

Unofficial [PortMaster](https://portmaster.games) support: PortMaster and the ports it installs run as non-Steam games in
Steam's session. Nothing from PortMaster is in the image; `duodeck-portmaster` downloads PortMaster's latest release
(MIT, from its GitHub page, checked against the release's `.md5`) on first start.

## Use

1. PortMaster is in Steam's library, in the **PortMaster** collection, from the first Steam start after the Steam
   account has signed in.
2. Start PortMaster from Steam. The first start downloads it, then its port list and images.
3. Install ports in PortMaster, or copy port zips to `/roms/ports/PortMaster/autoinstall/` and start PortMaster.
   Put game files where the port's instructions say, under `/roms/ports/<port>/`.
4. Quit PortMaster. If ports were installed or removed, Steam restarts (about a minute here) and comes back with a
   shortcut for every installed port in the **PortMaster** collection, with artwork from the port's `cover` and
   `screenshot` images. Ports added or removed outside PortMaster show up at the next Steam start.

## How it works

- **Folders.** PortMaster's `control.txt` always uses `/roms/ports/PortMaster`, whatever `XDG_DATA_HOME` says, and
  ports install to `/roms/ports`. The image creates `/roms/ports`, owned by `steam`.
- **Identity.** PortMaster names the firmware after `OS_NAME` in `/etc/os-release`, so the image adds
  `OS_NAME="DuoDeck"` there. PortMaster then sources `mod_DuoDeck.txt` and `libgl_DuoDeck.txt`
  (`/usr/lib/duodeck/portmaster/`), which `duodeck-portmaster` copies into PortMaster's folder on every start.
  PortMaster's own Python code treats DuoDeck as a generic platform.
- **No sudo.** Ports run as `steam`, and `ESUDO` is empty. Ports mount their runtimes (Mono, Godot, ...) with
  `$ESUDO mount <image>.squashfs <dir>`, which needs root. `duodeck-port` and `duodeck-portmaster` put
  `/usr/lib/duodeck/port-shims` first in `PATH`: its `mount` mounts squashfs images with `squashfuse` and passes
  anything else to the real `mount`, and its `umount` undoes that. `PM_CAN_MOUNT=N` makes PortMaster's
  `bind_directories` use symlinks instead of bind mounts. `duodeck-port` unmounts whatever a port left mounted when
  it exits, as Steam counts the game as running while a `squashfuse` process is left.
- **Steam's environment.** Both wrappers drop Steam's `LD_LIBRARY_PATH` and `LD_PRELOAD`, as `duodeck-love` does.
- **No Steam account access.** Valve's `libsteam_api.so` finds the running Steam client only through `$HOME/.steam`
  (`steam.pid` and `sdkarm64/steamclient.so`). `duodeck-port` gives ports `~/.duodeck-port-home` as `HOME`, with
  links to the real `.config`, `.local` and `.cache` and no `.steam`, so a port that ships Valve's library cannot
  reach Steam or the signed-in account: `SteamAPI_Init` fails as it does with Steam not running, and ports run as
  they would without Steam. Files a port writes straight into `$HOME` go to that folder.
- **Graphics.** Ports draw into gamescope through Xwayland. PortMaster's default for OpenGL ports is gl4es on GBM
  (`LIBGL_FB=4`), which needs the DRM device that gamescope holds, so `libgl_DuoDeck.txt` leaves gl4es off and ports use
  Mesa's OpenGL, as on ROCKNIX. `duodeck-port` sets `LD_LIBRARY_PATH` to `/usr/lib/duodeck/mesa-nollvm/lib`, a Mesa
  built without LLVM; the system Mesa stays as it is for everything else.
- **Mesa without LLVM.** PortMaster's Mono runtime exports the LLVM it was built with (15,000 `LLVM*` and LLVM data
  symbols in `mono-sgen`). With Arch's Mesa, its `libLLVM.so.23` binds to Mono's copies when it loads and crashes
  (`SIGSEGV` in `SDL_CreateWindow`). `duodeck-mesa-nollvm` (`packages/duodeck-mesa-nollvm`) is the same Mesa version
  built with only Panfrost and softpipe and no LLVM: `libGLX_mesa`, `libEGL_mesa`, `libgbm` and its own
  `libgallium-<version>-duodeck-nollvm.so`. glvnd's `libGL` and `libEGL` find these by name, so `LD_LIBRARY_PATH`
  selects them. Panfrost's built-in shaders are OpenCL C, so the build first makes Mesa's shader compilers with LLVM,
  then builds the libraries with those and without LLVM. The package also patches Mesa to skip `GL_GENERATE_MIPMAP`
  for ASTC textures: Mesa cannot encode ASTC, its software path then treats the ASTC image as uncompressed and
  overruns its buffers (`glGenerateMipmap` already rejects ASTC).
- **Controls.** Steam Input stays on for port shortcuts: ports see Steam's virtual controller, which is in SDL's
  controller database, and PortMaster's `gptokeyb` works with it.
- **Controller mappings.** PortMaster does not know DuoDeck's controllers, so `get_controls` would put its whole
  `gamecontrollerdb.txt` (460 KB) into `SDL_GAMECONTROLLERCONFIG`, and Linux refuses to start a program with an
  environment string over 128 KiB. `mod_DuoDeck.txt` keeps the mappings of the connected controllers.
- **Console and services.** `PM_CUR_TTY=/dev/null` and `CUR_TTY=/dev/null`, as `steam` cannot write to `/dev/tty0`.
  PortMaster's `pm_finish` restarts ArkOS's `oga_events` service; the `systemctl` shim adds `--no-ask-password`, so
  that does not wait for a password and keep the game running in Steam.

### Steam shortcuts

Steam reads its shortcuts, artwork and collections when it starts and overwrites those files with its own copy, so
`duodeck-ports-sync` edits them only while Steam is not running: `duodeck-steam` runs it before every Steam start.
When PortMaster quits, `duodeck-portmaster` runs `duodeck-ports-sync --check`, which only reads; if Steam is out of
date it runs `duodeck-steam-restart`, which asks Steam to quit (`steam -shutdown`) and leaves a flag that makes
`duodeck-steam` start it again instead of ending the session. Steam's debugging port is not needed.

For the account that signed in last (`config/loginusers.vdf`), under `userdata/<account>/config/`:

- `shortcuts.vdf`: one entry per port, recognised by its command line `duodeck-port "/roms/ports/<Port>.sh"` (and
  `duodeck-portmaster` for PortMaster). Other entries are kept byte for byte. A shortcut whose script is gone is
  removed, with its artwork.
- `grid/<appid>p.png`, `_hero.png`, `_logo.png` and `<appid>.png`: the artwork, written again only when the port's
  images change (`~/.local/share/duodeck/ports-sync.json`). Icons are in `~/.local/share/duodeck/icons/`. The sync
  starts `duodeck-ports-sync --art` in the background at idle priority, so Steam's start never waits for artwork;
  a new shortcut shows Steam's placeholder until its next start. The job's log is
  `~/.local/share/duodeck/ports-sync-art.log`.
- `localconfig.vdf`, `WebStorage` > `user-collections`: Steam keeps non-Steam shortcuts out of the synced part of a
  collection and lists them here, per machine. Only the **PortMaster** collection's list changes.
- `cloudstorage/cloud-storage-namespace-1.json`: Steam's local copy of the synced collections. It is changed only
  when no **PortMaster** collection exists: the new collection is added without a server version and its key is
  listed in `cloud-storage-namespace-1.modified.json`, as Steam does with collections changed offline, so Steam
  merges it with the server's copy and uploads it when it connects. If Steam has not synced this storage on the
  device yet, the collection waits for the next start.

Each edited file is copied to `~/.local/share/duodeck/ports-sync-backup/` first, as it was before the last sync.

## Ports checked

Checked on 2026-11-27 with PortMaster 2026.11.17-0700, each started from its Steam shortcut in the Steam session:

| Port | Result |
|---|---|
| PortMaster | Installs on first start, downloads its port list, images and the Mono runtime, autoinstalls zips. Draws at 640x480; D-pad, A and B work through Steam Input. Quitting it restarts Steam when ports changed. |
| GreenOvercast | Draws its service menu; D-pad moves the selection. Not signed in, so streaming is untested. Hardware decoding: Rockchip MPP fails (no DMA heap for `steam`), it falls back to `v4l2-request`. |
| The Swapper | Its first-run setup (PortMaster's patcher, ASTC textures) completes, Mono starts from its squashfuse mount and the game draws its first screen. All text is drawn as blank boxes; see below. |
| DAVE THE DIVER | Its setup runs and stops with `NoGameAssets`, as no APKs were supplied. |

Checked again on 2026-11-29 with the same PortMaster, through its own screens: Ready to Run Ports > 2048 > Install
reported success; quitting PortMaster restarted Steam, which came back with a **2048** shortcut in the **PortMaster**
collection (its artwork job took 1.4 s). From that shortcut 2048 (a libretro core that the port runs with the system
RetroArch) drew its title screen and took Start and the D-pad. OpenBlok, started from its shortcut, drew its main
menu. Stopping each from Steam left no port process behind.

Stopping GreenOvercast and The Swapper from Steam ended them, and Steam showed them as no longer running, with no
`squashfuse` mount left. GreenOvercast was checked again with the Mesa without LLVM, started directly instead of from
Steam: it draws its service menu.

Checked on 2026-11-29, with Steam running: a test port that loads Valve's `libsteam_api.so` (the x86-64 build from an
installed Steam game, run through FEX) and calls `SteamAPI_IsSteamRunning`. With the session's `HOME` it found Steam
and `steamclient.so`; through `duodeck-port` it found neither, `SteamAPI_Init` returned false and no `steamclient.so`
was loaded. 2048, OpenBlok and The Swapper, started from their shortcuts, drew as before.

### Sound

Checked on 2026-11-27 on the internal speaker (`alsa_output.platform-sound.HiFi__Speaker__sink`, volume 50 %), each
port started from its Steam shortcut. The level is the RMS and peak (of 32767) of the default sink's monitor, which
comes before the sink volume.

| Port | Audio stream | Level | Result |
|---|---|---|---|
| PortMaster | `python3.14` (pugwash through SDL2_mixer), SDL's PipeWire driver, not corked | RMS 720-820, peak 9300-9900 (menu music, steady) | Plays |
| The Swapper | `mono-sgen` (SDL's PipeWire driver), not corked | RMS 1900-3400, peak 7000-11000 (menu music) | Plays; the stream shows up after about 40 s, once the game is at its menu |
| GreenOvercast | `webrtc_stream.aarch64` (SDL), not corked | RMS 0, peak 0, also while moving through the menu | Stream opens and is silent: it has no menu sounds and is not signed in |

Every port's stream goes through Steam's per-game audio group (`pw-audio-namespace`) into the speaker sink, with no
errors in the port logs. None of the launch scripts sets `SDL_AUDIODRIVER`; SDL (sdl2-compat over SDL3) picks PipeWire.
A tone played as `steam` through ALSA's `default` and `pipewire` devices, `paplay`, and SDL with the `pipewire`,
`pulseaudio` and `alsa` drivers reached the sink every time, so ports that bring their own audio setup are covered. The
sink counted four underruns since boot and none while The Swapper played for 30 s. Whether the speaker itself is
audible was not checked by ear.

## 32-bit (armhf) ports

`duodeck-armhf` (`packages/duodeck-armhf`) puts a 32-bit ARM userland next to the 64-bit system, as PortMaster
expects for its `PORT_32BIT=Y` ports (gmloader, so-loader ports such as BioShock):

- **Layout.** The libraries are in `/usr/lib32` and the loader is `/usr/lib/ld-linux-armhf.so.3`, which the kernel
  finds through the ELF interpreter path. `duodeck-port` adds `/usr/lib32` to `LD_LIBRARY_PATH`; the dynamic loader
  skips libraries of the other architecture, so 64-bit ports never load them. They are Arch Linux ARM's armv7h
  packages (glibc, libstdc++, SDL3 with sdl2-compat, SDL2 image/mixer/ttf, X11 and Wayland client libraries, ALSA,
  PulseAudio and PipeWire client libraries, OpenAL, FreeType, image and audio codecs, and what their ELF files need,
  76 packages; `roots.txt` and
  `reach.py` choose them), unpacked without a package manager.
- **Mesa and Panfrost.** A 32-bit Mesa 26.3.1 (the version of the 64-bit one) with only Panfrost and softpipe and
  no LLVM, built by cross-compiling in Docker (`mesa.sh`), identifying itself as `26.3.1-duodeck-armhf`. It draws on
  the same Mali-G52 as the 64-bit one.
- **Size.** The package is 25 MB (xz) and 81 MiB installed, of which the Mesa drivers are about a fifth.
- **Sound.** PipeWire's and SPA's plugin directories are compiled in as `/usr/lib`, so `mod_DuoDeck.txt` sets
  `SPA_PLUGIN_DIR` and `PIPEWIRE_MODULE_DIR` to `/usr/lib32/...` for ports that set `PORT_32BIT=Y`.
- **Address space.** BioShock's loader maps memory below 32 KiB, which the ARM kernel default for `vm.mmap_min_addr`
  (32768) forbids to a user that is not root; `/etc/sysctl.d/60-armhf.conf` sets it to 4096.

### 32-bit ports checked

Checked in the Steam session on the RG DS, each started from its Steam shortcut. The four
gmloader ports are Android GameMaker games, flattened from the user's handheld; they run as armhf programs.

| Port | Draws | Sound | Input |
|---|---|---|---|
| Lineoff | Yes, on Panfrost | Plays | Not tried |
| Snaklipse | Yes, on Panfrost | Plays | Not tried |
| Battalion | Yes, on Panfrost | Silent at its menus | Works |
| Sokobrawn | Yes, on Panfrost | Silent at its menus | Not tried |

Whether the silent menus are the games' own (they have no menu sound) was not checked.

BioShock (a so-loader port of the iOS release, 32-bit) first stopped at `Objective-C runtime: MissingEGLDisplay`.
SDL on X11 takes a GLX context for OpenGL ES when Mesa offers one, and the port reads its display from the current
EGL context, which a GLX context does not have. `mod_DuoDeck.txt` now sets `SDL_VIDEO_FORCE_EGL=1` (and the SDL 2 name)
for `PORT_32BIT=Y` ports; with it BioShock starts from its Steam shortcut, draws its main menu and uses the
`duodeck-armhf` Mesa and Panfrost. Only the menu was reached: no new game, no sound check, no gameplay. The
re-check of Lineoff after the change drew as before.

### Dual-screen ports

A port that drives a second screen looks for it as a second display of its X server (SDL's display list) and, for
some, in `DEVICE_HAS_DUAL_SCREEN`. ROCKNIX gives it that with two sway outputs. `duodeck-port` does the same here: it
sets `DEVICE_HAS_DUAL_SCREEN=Y` and, when gamescope has `--secondary-output`, writes `GAMESCOPE_SECOND_MONITOR` (the
panel's width and height) on the game server's root window. gamescope 1.13 then adds a second RandR monitor to the
right of the main one (`packages/gamescope/README.md`, "Second monitor"), and a window placed there is shown on the
second panel and gets its touches. The bottom-screen app gives the panel up while the window exists and takes it back
when it goes. No port is changed. The property is removed when the port exits.

Checked on 2026-12-01 with an aarch64 dual-screen port (640x480 per screen) from its Steam shortcut, package
3.17.0-1.13:

| Check | Result |
|---|---|
| Monitors | `xrandr --listmonitors` on the game's server: `gamescope 640x480+0+0` and `gamescope-2 640x480+640+0`; the game logged `Second screen: 640x480` |
| Both screens | `video_port1` (main) scanned out the title screen; `video_port0` (second) the starfield with the game's FPS counter, 30 fps |
| Touch | A tap on the second panel (`fe5e0000.i2c`) reached the game's X server as XI2 touch events at x = 1119.98 (inside the second monitor); a tap on the main panel as pointer motion and button events. The port's own log has no touch line either way |
| Hand back | After quitting: the property was gone, one monitor, and the bottom-screen app was on the second panel again |
| Single-screen port | Lineoff started with the same environment (it sees two monitors) and drew on the main screen; the second panel stayed on the bottom-screen app |

BioShock (32-bit, 640x480 per screen, same package) from its Steam shortcut: two monitors on the game's server;
`video_port1` scanned out the main menu and `video_port0` the port's own second-screen art (a leather panel with the
BioShock title and an empty frame). A tap on the second panel arrived as XI2 touch events at x = 1119.98, as with
the aarch64 port; the panel is static in the menu, so there was no visible reaction. After quitting the monitor count went back
to one.

Not checked: a touch that either game acts on (both were left at their title or menu), gameplay on the second screen,
and dual-screen ports other than these two.

### Frame rate, RG DS and H700

BioShock's main menu, 20 s, from its Steam shortcut (RG DS, 1992 MHz, `duodeck-armhf` Mesa): 59.9 fps app frame rate
with a 1 % low of 39.2 and a 95th percentile frame time of 18.4 ms. With `vblank_mode=0` the app rate was the same
(59.9, 1 % low 43.0): the port paces itself at 60 fps, which is the on-screen overlay's 59.2. On the RG40XX-H
(KNULLI) the same menu measured 59.1 fps. The menu is not a gameplay load and the port warns that busy scenes can
drop below 30 fps; none was measured.

The aarch64 port's title screen, 20 s windows from its Steam shortcut (RG DS) and from EmulationStation (RG40XX-H on
KNULLI): 55.5 fps on the RG DS and 54.9 on the H700. With `vblank_mode=0` the RG DS reached 60.6. Its menus
run at 30 fps on the RG DS, the game's own rate there. The title scene is the same on both; no
slowdown of the RG DS against the H700 was found, but gameplay was not reached for either game, so busy scenes are
not compared.

## Limits

- **The Swapper draws its text as blank boxes.** The port's `libtexture_astc.so` replaces texture uploads with ASTC
  images from its cache, level 0 only, and the game asks for its other mipmap levels with `GL_GENERATE_MIPMAP`. Mesa
  cannot make ASTC mipmaps, so these textures stay incomplete. Its font and detail textures, which the port already
  leaves uncompressed under gl4es, show it: with those left uncompressed the menu text draws correctly. The fix
  belongs in the port; with the port's ASTC hook off, the whole menu draws correctly.
- 32-bit ports run on the `duodeck-armhf` userland (see above). Ports that need other 32-bit libraries than its list are
  untested.
- Ports that bring their own SDL built for KMSDRM only, or that draw with gl4es on GBM regardless of `libgl_*.txt`,
  cannot draw inside gamescope.
- No Debian 11 compatibility libraries are installed. Ports that need libraries a CFW has but Arch does not are
  untested.
- PortMaster's own detection counts one analog stick, because it reads the wrong ADC. DuoDeck sets `ANALOG_STICKS=2`
  and adds `analog_2` to the capabilities: `duodeck-portmaster` corrects PortMaster's cached device info before and
  after each PortMaster run, and `mod_DuoDeck.txt` does the same for a port that starts before that. After a PortMaster
  update, the GUI shows one stick until the next time it is started from Steam.
