# PortMaster

Unofficial [PortMaster](https://portmaster.games) support: PortMaster and the ports it installs run as non-Steam games in
Steam's session. Nothing from PortMaster is in the image; `duodeck-portmaster` downloads PortMaster's latest release (MIT,
from its GitHub page, checked against the release's `.md5`) on first start.

## Use

1. PortMaster is in Steam's library, in the **PortMaster** collection, from the first Steam start after sign-in.
2. Start it from Steam. The first start downloads it, then its port list and images.
3. Install ports in PortMaster, or copy port zips to `/roms/ports/PortMaster/autoinstall/` and start PortMaster. Put game
   files where the port says, under `/roms/ports/<port>/`.
4. Quit PortMaster. If ports were installed or removed, Steam restarts (about a minute) and comes back with a shortcut
   for every installed port in the **PortMaster** collection, with artwork from the port's `cover` and `screenshot`
   images. Ports changed outside PortMaster show up at the next Steam start.

## How it works

- **Folders.** PortMaster's `control.txt` always uses `/roms/ports/PortMaster`, and ports install to `/roms/ports`
  (created by the image, owned by `steam`).
- **Identity.** The image adds `OS_NAME="DuoDeck"` to `/etc/os-release`, so PortMaster sources `mod_DuoDeck.txt` and
  `libgl_DuoDeck.txt` (`/usr/lib/duodeck/portmaster/`, copied into PortMaster's folder on every start). PortMaster's own
  Python code treats DuoDeck as a generic platform.
- **No sudo.** Ports run as `steam` with `ESUDO` empty. `duodeck-port` and `duodeck-portmaster` put
  `/usr/lib/duodeck/port-shims` first in `PATH`: its `mount` mounts squashfs runtimes (Mono, Godot) with `squashfuse` and
  passes anything else to the real `mount`; `umount` undoes that; `systemctl` adds `--no-ask-password`, so PortMaster's
  `pm_finish` does not wait for a password. `PM_CAN_MOUNT=N` makes `bind_directories` use symlinks. `duodeck-port`
  unmounts what a port left mounted, as Steam counts the game as running while a `squashfuse` process remains.
- **Environment.** Both wrappers drop Steam's `LD_LIBRARY_PATH` and `LD_PRELOAD`. `PM_CUR_TTY=/dev/null` and
  `CUR_TTY=/dev/null` (`steam` cannot write `/dev/tty0`).
- **No Steam account access.** Valve's `libsteam_api.so` finds Steam only through `$HOME/.steam` and has no switch
  to turn that off. `duodeck-port` gives ports `~/.duodeck-port-home` as `HOME`, with links to the real `.config`,
  `.local` and `.cache` and no `.steam`, so `SteamAPI_Init` fails as with Steam not running and a port cannot reach the signed-in account. Files a port writes
  straight into `$HOME` go to that folder.
- **Graphics.** Ports draw into gamescope through Xwayland. PortMaster's default gl4es on GBM needs the DRM device that
  gamescope holds, so `libgl_DuoDeck.txt` leaves gl4es off and ports use Mesa's OpenGL, as on ROCKNIX. `duodeck-port`
  sets `LD_LIBRARY_PATH` to `/usr/lib/duodeck/mesa-nollvm/lib`.
- **Mesa without LLVM.** PortMaster's Mono runtime exports about 15,000 `LLVM*` symbols, which Arch's Mesa
  (`libLLVM.so.23`) binds to and crashes (`SIGSEGV` in `SDL_CreateWindow`). `duodeck-mesa-nollvm`
  (`packages/duodeck-mesa-nollvm`) is the same Mesa version with only Panfrost and no LLVM
  (`libGLX_mesa`, `libEGL_mesa`, `libgbm`, its own `libgallium`); glvnd finds them by name through `LD_LIBRARY_PATH`. It
  carries the system Mesa's OpenGL patches and compiler flags (`packages/mesa/README.md`): the Panfrost buffer fixes,
  the sRGB/linear batch sharing and the ASTC fixes. Without them a GameCube port's title ran at 40 fps instead of 54, and Brotato's menu cost twice
  the CPU per frame. The system Mesa stays as it is for everything else.
- **Controls.** Steam Input stays on for port shortcuts: ports see Steam's virtual controller, which is in SDL's
  controller database, and `gptokeyb` works with it. PortMaster does not know DuoDeck's controllers, so
  `mod_DuoDeck.txt` defines `get_controls` (as PortMaster's nuubOS module does): ports export only the mappings of
  connected controllers as `SDL_GAMECONTROLLERCONFIG`, and SDL gets the full file through `SDL_GAMECONTROLLERCONFIG_FILE`
  (the 460 KB `gamecontrollerdb.txt` as one environment string would exceed Linux's 128 KiB limit).

### Steam shortcuts

Steam reads shortcuts, artwork and collections at start and overwrites them with its own copy, so `duodeck-ports-sync`
edits them only while Steam is stopped: `duodeck-steam` runs it before every start. When PortMaster quits,
`duodeck-portmaster` runs `duodeck-ports-sync --check` (read-only) and, if Steam is out of date, `duodeck-steam-restart`,
which asks Steam to quit (`steam -shutdown`) and leaves a flag that makes `duodeck-steam` start it again instead of
ending the session.

For the account that signed in last (`config/loginusers.vdf`), under `userdata/<account>/config/`:

- `shortcuts.vdf`: one entry per port, recognised by its command line `duodeck-port "/roms/ports/<Port>.sh"` (and
  `duodeck-portmaster`). Other entries are kept byte for byte. A shortcut whose script is gone is removed with its
  artwork.
- `grid/`: artwork, rewritten only when the port's images change (`~/.local/share/duodeck/ports-sync.json`). Icons are in
  `~/.local/share/duodeck/icons/`. `duodeck-ports-sync --art` runs in the background at idle priority; a new shortcut
  shows Steam's placeholder until the next start (log: `~/.local/share/duodeck/ports-sync-art.log`).
- `localconfig.vdf` `WebStorage` > `user-collections`: Steam lists non-Steam shortcuts here, per machine. Only the
  **PortMaster** collection's list changes.
- `cloudstorage/cloud-storage-namespace-1.json`: changed only when no **PortMaster** collection exists. The new
  collection is added without a server version and listed in `cloud-storage-namespace-1.modified.json`, as Steam does for
  offline changes, so Steam merges it and uploads it when it connects. If Steam has not synced this storage on the device
  yet, the collection waits for the next start.

Each edited file is first copied to `~/.local/share/duodeck/ports-sync-backup/`.

## Ports checked

Each started from its Steam shortcut (PortMaster 2026.11.17-0700):

| Port | Result |
|---|---|
| PortMaster | Installs on first start, downloads its port list, images and the Mono runtime, autoinstalls zips. Draws at 640x480; D-pad, A and B work. Quitting restarts Steam when ports changed |
| 2048 | Installed from Ready to Run Ports; Steam came back with a shortcut. The libretro core runs with the system RetroArch and takes Start and the D-pad |
| OpenBlok | Marathon played at 59.6 fps. Needed `packages/sdl2-compat`: upstream `SDL_RenderSetScale` did not remove the logical scale, so the game's save-and-restore of the scale shrank the picture every frame. Its 16:9 picture is letterboxed on the 4:3 panel |
| GreenOvercast | Draws its service menu; D-pad works. Streaming untested (not signed in). Hardware decoding: Rockchip MPP fails (no DMA heap for `steam`), it falls back to `v4l2-request` |
| The Swapper | First-run setup (patcher, ASTC textures) completes, Mono starts from its squashfuse mount, menu and in-game text draw |
| DAVE THE DIVER | Setup runs and stops with `NoGameAssets` (no APKs supplied) |

Stopping a port from Steam ends it, Steam shows it as no longer running, and no `squashfuse` mount or port process is
left. A test port that loads Valve's `libsteam_api.so` found Steam with the session's `HOME`, and found nothing through
`duodeck-port`.

Sound: PortMaster and The Swapper play on the internal speaker; GreenOvercast opens a stream and is silent (no menu
sounds, not signed in). Every port's stream goes through Steam's per-game audio group into the speaker sink. No launch
script sets `SDL_AUDIODRIVER`; SDL picks PipeWire, and ports with their own ALSA, PulseAudio or PipeWire setup reach the
sink too. Audibility was not checked by ear.

## 32-bit (armhf) ports

`duodeck-armhf` (`packages/duodeck-armhf`) puts a 32-bit ARM userland next to the 64-bit system for ports with
`PORT_32BIT=Y` (gmloader, so-loader ports such as BioShock):

- Libraries are in `/usr/lib32` and the loader is `/usr/lib/ld-linux-armhf.so.3`. `duodeck-port` adds `/usr/lib32` to
  `LD_LIBRARY_PATH`; 64-bit programs skip them. They are 76 of Arch Linux ARM's armv7h packages (glibc, libstdc++, SDL3
  with sdl2-compat, SDL2 libraries, X11, Wayland, ALSA, PulseAudio and PipeWire client libraries, OpenAL, FreeType,
  codecs; `roots.txt` and `reach.py` choose them), unpacked without a package manager.
- A 32-bit Mesa 26.3.1 with only Panfrost and softpipe and no LLVM, cross-compiled in Docker (`mesa.sh`), identifying as
  `26.3.1-duodeck-armhf`, on the same Mali-G52.
- 25 MB (xz), 81 MiB installed.
- PipeWire's and SPA's plugin directories are compiled in as `/usr/lib`, so `mod_DuoDeck.txt` sets `SPA_PLUGIN_DIR` and
  `PIPEWIRE_MODULE_DIR` to `/usr/lib32/...` for these ports.
- BioShock's loader maps memory below 32 KiB, which the kernel default `vm.mmap_min_addr` (32768) forbids to non-root;
  `/etc/sysctl.d/60-armhf.conf` sets 4096.
- SDL on X11 takes a GLX context for OpenGL ES when Mesa offers one, and BioShock reads its display from the current EGL
  context (otherwise `MissingEGLDisplay`), so `mod_DuoDeck.txt` sets `SDL_VIDEO_FORCE_EGL=1` (and the SDL 2 name) for
  these ports.

Checked from Steam shortcuts: the gmloader ports Lineoff, Snaklipse, Battalion and Sokobrawn (Android GameMaker games)
draw on Panfrost; Lineoff and Snaklipse play sound, Battalion and Sokobrawn are silent at their menus (whether the games
have menu sound was not checked); Battalion's input works, the others' was not tried. BioShock starts, draws its main menu
and uses the armhf Mesa; no new game, sound or gameplay was reached.

### Dual-screen ports

A port that drives a second screen looks for a second display of its X server (SDL's display list) and, for some,
`DEVICE_HAS_DUAL_SCREEN`. `duodeck-port` sets `DEVICE_HAS_DUAL_SCREEN=Y` and, when gamescope has `--secondary-output`,
writes `GAMESCOPE_SECOND_MONITOR` (the panel's size) on the game server's root window. gamescope then adds a second RandR
monitor to the right of the main one ([packages/gamescope/README.md](../packages/gamescope/README.md), "Second
monitor"); a window placed there is shown on the second panel and gets its touches. The bottom-screen app gives the panel
up while the window exists (and while Steam's menu or Quick Access is open over the port, it has it again). The property is
removed when the port exits. No port is changed.

Checked with an aarch64 dual-screen port and BioShock: taps on the second panel arrive as touch events inside the second
monitor, and after the port quits the bottom-screen app is back. A single-screen port started the same way draws on the
main screen. Not checked: a touch a game acts on, gameplay on the second screen, other dual-screen ports.

### The port menu chord

Most PortMaster devices have a Guide key that opens the port's own menu (`gptokeyb` sends the key in the port's `.gptk`
`guide =` line; RetroArch ports use `input_menu_toggle`). Here Steam and Quick Access are the two keys under the left
stick and each opens a Steam overlay; pressing both together while a port runs sends the port's menu key instead,
through InputPlumber's keyboard target.

`duodeck-port` reads the key from the port's own config only (the `guide =` line of the `.gptk` its script passes to
`gptokeyb -c`, or `input_menu_toggle` in its `retroarch.cfg`) and writes `<pid> <key>` to
`$XDG_RUNTIME_DIR/duodeck-port.chord`, which InputPlumber (patch 0012, `hold_chord` in `50-anbernic_rg_ds.yaml`) uses
while that process exists. A port with no known key gets no file and its Steam and Quick Access keys are untouched.
Known keys: 2048 (RetroArch) F1, Brotato Enter (its `guide = enter`); none for Gold Miner, Sokobrawn, Battalion,
Snaklipse, OpenBlok and Lineoff.

Steam opens its menu on key release, so a lone press cannot be told from half a chord. InputPlumber holds a press back
for up to 50 ms; if the second key comes the pair becomes the menu key, otherwise the press goes through. A key released
inside the window is let through at once, its release at most 16 ms later; a key held longer is not delayed. Measured over
a running 2048, 15 taps each: a 100 ms tap of Steam opened the menu in 54 ms with the gate against 233 ms without; only a
30 ms Quick Access tap is slower with it (by 18-25 ms).

Known gap: a port whose overlay (such as `sbc-port-overlay`) opens only when SDL sees the controller's Guide button
released alone within 0.5 s ignores the chord.

### Ending a port

`duodeck-port` runs the script in its own process group and on exit or SIGTERM signals the whole group (TERM, then KILL
after 5 s); otherwise the emulator and `gptokeyb` stayed running and kept Steam's reaper, and so the game, alive. Through
Steam's menu (Exit game) a port is gone 1.2-1.7 s after the Confirm release.

### Frame rate

BioShock's main menu: 59.9 fps on the RG DS (1992 MHz, armhf Mesa; 1 % low 39.2 fps), 59.1 fps on the RG40XX-H (KNULLI);
it paces itself at 60. An aarch64 dual-screen port's title screen: 55.5 fps on the RG DS, 54.9 on the H700. No slowdown of
the RG DS against the H700 was found, but gameplay was not reached for either game.

## Limits

- 32-bit ports needing libraries outside `duodeck-armhf`'s list are untested.
- Ports that bring their own SDL built for KMSDRM only, or draw with gl4es on GBM regardless of `libgl_*.txt`, cannot draw
  inside gamescope.
- No Debian 11 compatibility libraries are installed; ports needing libraries a CFW has but Arch does not are untested.
- PortMaster's own detection counts one analog stick (it reads the wrong ADC). `duodeck-portmaster` corrects its cached
  device info to `ANALOG_STICKS=2` with `analog_2` before and after each run, and `mod_DuoDeck.txt` does the same for a
  port started before that. After a PortMaster update the GUI shows one stick until it is next started from Steam.
