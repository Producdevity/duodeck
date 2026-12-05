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
  then builds the libraries with those and without LLVM. It carries the system Mesa's two ASTC patches
  (`packages/mesa/README.md`): `GL_GENERATE_MIPMAP` on an ASTC texture makes real ASTC mipmaps, where stock Mesa
  overran its buffers.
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

Each started from its Steam shortcut in the Steam session (PortMaster 2026.11.17-0700):

| Port | Result |
|---|---|
| PortMaster | Installs on first start, downloads its port list, images and the Mono runtime, autoinstalls zips. Draws at 640x480; D-pad, A and B work through Steam Input. Quitting it restarts Steam when ports changed |
| 2048 | Installed from Ready to Run Ports; Steam came back with a **2048** shortcut in the **PortMaster** collection. The libretro core runs with the system RetroArch, draws its title screen and takes Start and the D-pad |
| OpenBlok | Marathon played (moves, rotations, soft and hard drops, score 266), 59.6 app fps. The game screen was black until `packages/sdl2-compat`: sdl2-compat 2.32.74 (and upstream main) reports the logical scale in `SDL_RenderGetScale` but did not remove it in `SDL_RenderSetScale`, so the game's save-and-restore of the scale shrank the picture every frame. Its windowed 960x540 (16:9) picture is letterboxed on the 4:3 panel |
| GreenOvercast | Draws its service menu; D-pad moves the selection. Not signed in, so streaming is untested. Hardware decoding: Rockchip MPP fails (no DMA heap for `steam`), it falls back to `v4l2-request` |
| The Swapper | First-run setup (PortMaster's patcher, ASTC textures) completes, Mono starts from its squashfuse mount and the game draws its first screen. Menu and in-game text draw (blank boxes before Mesa's ASTC mipmap patch, `packages/mesa/README.md`) |
| DAVE THE DIVER | Its setup runs and stops with `NoGameAssets`, as no APKs were supplied |

Stopping a port from Steam ends it, Steam shows it as no longer running, and no `squashfuse` mount or port process is left.
A test port that loads Valve's `libsteam_api.so` (the x86-64 build, through FEX) found Steam and `steamclient.so` with the
session's `HOME`; through `duodeck-port` it found neither and `SteamAPI_Init` returned false.

Sound, on the internal speaker: PortMaster (menu music through SDL's PipeWire driver) and The Swapper play;
GreenOvercast opens a stream and is silent (no menu sounds, not signed in). Every port's stream goes through Steam's
per-game audio group (`pw-audio-namespace`) into the speaker sink. None of the launch scripts sets `SDL_AUDIODRIVER`;
SDL (sdl2-compat over SDL3) picks PipeWire, and ports that bring their own audio setup (ALSA, PulseAudio, PipeWire)
reach the sink too. Whether the speaker itself is audible was not checked by ear.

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

Each started from its Steam shortcut. The four gmloader ports are Android GameMaker games, run as armhf programs.

| Port | Draws | Sound | Input |
|---|---|---|---|
| Lineoff | Yes, on Panfrost | Plays | Not tried |
| Snaklipse | Yes, on Panfrost | Plays | Not tried |
| Battalion | Yes, on Panfrost | Silent at its menus | Works |
| Sokobrawn | Yes, on Panfrost | Silent at its menus | Not tried |

Whether the silent menus are the games' own (they have no menu sound) was not checked.

BioShock (a so-loader port of the iOS release, 32-bit) first stopped at `Objective-C runtime: MissingEGLDisplay`. SDL on X11
takes a GLX context for OpenGL ES when Mesa offers one, and the port reads its display from the current EGL context, which a
GLX context does not have. `mod_DuoDeck.txt` therefore sets `SDL_VIDEO_FORCE_EGL=1` (and the SDL 2 name) for `PORT_32BIT=Y`
ports. With it BioShock starts from its Steam shortcut, draws its main menu and uses the `duodeck-armhf` Mesa and Panfrost.
Only the menu was reached: no new game, no sound check, no gameplay.

### Dual-screen ports

A port that drives a second screen looks for it as a second display of its X server (SDL's display list) and, for some, in
`DEVICE_HAS_DUAL_SCREEN`. ROCKNIX gives it that with two sway outputs. `duodeck-port` does the same here: it sets
`DEVICE_HAS_DUAL_SCREEN=Y` and, when gamescope has `--secondary-output`, writes `GAMESCOPE_SECOND_MONITOR` (the panel's width
and height) on the game server's root window. gamescope 1.13 then adds a second RandR monitor to the right of the main one
(`packages/gamescope/README.md`, "Second monitor"), and a window placed there is shown on the second panel and gets its
touches. The bottom-screen app gives the panel up while the window exists and takes it back when it goes, and has it
again while Steam's menu or Quick Access is open over the port. No port is changed. The property is removed when the port exits.

A tap on the second panel reaches the game's X server as touch events inside the second monitor, and after the port
quits there is one monitor again and the bottom-screen app is back on the second panel (checked with an aarch64
dual-screen port and BioShock). A single-screen port started with the same environment (it sees two monitors) draws on
the main screen and leaves the second panel to the bottom-screen app. Not checked: a touch that either game acts on
(both were left at their title or menu), gameplay on the second screen, and other dual-screen ports.

### The port menu chord

Most PortMaster devices have a Guide (FN) key that opens the port's own menu: `gptokeyb` turns it into the key named
by the `guide =` line of the port's `.gptk` file, and RetroArch ports use `input_menu_toggle`. Here Steam and Quick Access
are the two keys under the left stick, and each opens a Steam overlay. Pressing both together while a port runs sends
that port's menu key instead, through InputPlumber's keyboard target.

`duodeck-port` reads the key from the port's own config only: the `guide =` line of the `.gptk` file its script passes
to `gptokeyb -c`, or, for a script that starts RetroArch, `input_menu_toggle` from the port's `retroarch.cfg`. It writes
`<pid> <key>` to `$XDG_RUNTIME_DIR/duodeck-port.chord`; InputPlumber (patch 0012, `hold_chord` in
`50-anbernic_rg_ds.yaml`) uses the file while that process exists, and `duodeck-port` removes it when the port ends. A
port with no known key gets no file, so its Steam and Quick Access presses are never touched, as with no port running.
Found so far: 2048 (RetroArch) F1, Brotato Enter (its `guide = enter`; Enter confirms in its menus, its pause key is
Escape), and no key for Gold Miner, Sokobrawn, Battalion, Snaklipse, OpenBlok and Lineoff.

Steam opens its menu when the key is released, so a lone press cannot be told from the first half of a chord. While a key
is held, InputPlumber holds back its press for up to 50 ms; if the second key comes the pair becomes the menu key, if
not the press goes through. A key released inside the window is let through at once, with its release written at most
16 ms later (InputPlumber's minimum event spacing); a key held longer than the window is not delayed at all. Measured
over a running 2048 with the gate off and on, alternating, 15 taps each (key release to Steam's overlay changing, median
in ms, off / on): a 100 ms tap of Steam opened in 233 / 54 and closed in 103 / 72, of Quick Access opened in 41 / 48 and
closed in 75 / 65; a 30 ms tap (shorter than a hand makes) of Steam opened in 202 / 83 and closed in 116 / 101, of Quick
Access opened in 47 / 72 and closed in 79 / 97. Only the 30 ms Quick Access tap is slower with the gate, by 18 to 25 ms;
Steam's own timing varies from tap to tap by about 30 to 290 ms for opening the menu without the gate.

The keyboard target never gets an event from the RG DS's own buttons: nothing is mapped to keys, and no event arrived
at idle or while every button and stick was moved.

Known gap: a port whose overlay (such as `sbc-port-overlay`) opens only when SDL sees the controller's Guide button
released alone within 0.5 s; SDL does not report the keyboard to it, so the chord does nothing there and its Steam and
Quick Access keys behave as they do for any game.

Ending a port. `duodeck-port` runs the script in its own process group and, on exit or SIGTERM, signals the whole
group (TERM, then KILL after 5 s). A SIGTERM to the old `duodeck-port` ended only the script and left the emulator and
`gptokeyb` running, which kept Steam's reaper, and so the game, alive. Through Steam's menu (Steam button, Exit game,
Confirm) a port is gone 1.2 to 1.7 s after the Confirm release and nothing of it is left 1.6 to 2.1 s after (Brotato,
Gold Miner; 2048 within 2.8 s).

### Frame rate, RG DS and H700

BioShock's main menu: 59.9 fps on the RG DS (1992 MHz, `duodeck-armhf` Mesa; 1 % low 39.2, p95 frame time 18.4 ms) and 59.1
fps on the RG40XX-H (KNULLI). The port paces itself at 60 fps (`vblank_mode=0` made no difference), and warns that busy
scenes can drop below 30 fps; none was measured. The aarch64 dual-screen port's title screen: 55.5 fps on the RG DS and 54.9
on the H700 (60.6 on the RG DS with `vblank_mode=0`); its menus run at its own 30 fps on the RG DS. No slowdown of the RG DS
against the H700 was found, but gameplay was not reached for either game.

## Limits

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
