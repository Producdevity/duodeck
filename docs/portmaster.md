# PortMaster

Unofficial [PortMaster](https://portmaster.games) support: PortMaster and the ports it installs run as non-Steam games in
Steam's session. Nothing from PortMaster is in the image; `duodeck-portmaster` downloads PortMaster's latest release
(MIT, from its GitHub page, checked against the release's `.md5`) on first start.

## Use

1. Add PortMaster to Steam once, with Steam's debugging port on (see below), as root:
   `runuser -u steam -- duodeck-ports-sync`. This creates the **PortMaster** shortcut and collection.
2. Start PortMaster from Steam. The first start downloads it, then its port list and images.
3. Install ports in PortMaster, or copy port zips to `/roms/ports/PortMaster/autoinstall/` and start PortMaster.
   Put game files where the port's instructions say, under `/roms/ports/<port>/`.
4. When PortMaster quits it runs `duodeck-ports-sync`, which gives every installed port a Steam shortcut in the
   **PortMaster** collection, with artwork from the port's `cover` and `screenshot` images.

`duodeck-ports-sync` talks to Steam through its debugging port, which is off by default: set `CDP_PORT=8080` in
`/etc/duodeck/session.conf` and restart `steam-session`. Without it, PortMaster runs, but its exit skips the sync.
In some test sessions with the port on, Steam's Library showed "Cannot read properties of undefined (reading
'values')" until Steam was restarted; the cause was not found. With the port off, the Library showed the
**PortMaster** collection normally.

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
- **Graphics.** Ports draw into gamescope through Xwayland. PortMaster's default for OpenGL ports is gl4es on GBM
  (`LIBGL_FB=4`), which needs the DRM device that gamescope holds, so `libgl_DuoDeck.txt` leaves gl4es off and ports use
  Mesa's OpenGL, as on ROCKNIX.
- **Controls.** Steam Input stays on for port shortcuts: ports see Steam's virtual controller, which is in SDL's
  controller database, and PortMaster's `gptokeyb` works with it.
- **Controller mappings.** PortMaster does not know DuoDeck's controllers, so `get_controls` would put its whole
  `gamecontrollerdb.txt` (460 KB) into `SDL_GAMECONTROLLERCONFIG`, and Linux refuses to start a program with an
  environment string over 128 KiB. `mod_DuoDeck.txt` keeps the mappings of the connected controllers.
- **Console and services.** `PM_CUR_TTY=/dev/null` and `CUR_TTY=/dev/null`, as `steam` cannot write to `/dev/tty0`.
  PortMaster's `pm_finish` restarts ArkOS's `oga_events` service; the `systemctl` shim adds `--no-ask-password`, so
  that does not wait for a password and keep the game running in Steam.

Shortcuts made by `duodeck-ports-sync` run `duodeck-port "/roms/ports/<Port>.sh"` and are recognised by that command
line, so other shortcuts and collections are left alone. A shortcut whose script is gone is removed. Artwork is
written again only when the port's images change (`~/.local/share/duodeck/ports-sync.json`).

## Ports checked

Checked on 2026-11-27 with PortMaster 2026.11.17-0700, each started from its Steam shortcut in the Steam session:

| Port | Result |
|---|---|
| PortMaster | Installs on first start, downloads its port list, images and the Mono runtime, autoinstalls zips. Draws at 640x480; D-pad, A and B work through Steam Input. Quitting it runs the sync. |
| GreenOvercast | Draws its service menu; D-pad moves the selection. Not signed in, so streaming is untested. Hardware decoding: Rockchip MPP fails (no DMA heap for `steam`), it falls back to `v4l2-request`. |
| The Swapper | Its first-run setup (PortMaster's patcher, ASTC textures) completes, and Mono starts from its squashfuse mount. The game then crashes creating its window, see below. |
| DAVE THE DIVER | Its setup runs and stops with `NoGameAssets`, as no APKs were supplied. |

Stopping GreenOvercast from Steam ended it, and Steam showed it as no longer running. After The Swapper crashed, no
`squashfuse` mount was left. Sound was not checked.

## Limits

- **Mono ports crash when they start OpenGL.** PortMaster's Mono runtime exports the LLVM it was built with (15,000
  `LLVM*` and LLVM data symbols in `mono-sgen`). Arch's Mesa loads its own `libLLVM.so.23`, whose start-up code then
  binds to Mono's copies and crashes (`SIGSEGV` in `SDL_CreateWindow`, under `glXChooseVisual` and `dlopen` of
  `libLLVM`). Presumably the CFWs PortMaster targets build Mesa without LLVM; that was not checked. Fixing it needs a
  Mesa without LLVM, or a Mono without exported LLVM symbols.
- Only aarch64 ports. 32-bit (armhf) ports need a 32-bit userland, which DuoDeck does not have.
- Ports that bring their own SDL built for KMSDRM only, or that draw with gl4es on GBM regardless of `libgl_*.txt`,
  cannot draw inside gamescope.
- No Debian 11 compatibility libraries are installed. Ports that need libraries a CFW has but Arch does not are
  untested.
- PortMaster reports one analog stick (`ANALOG_STICKS=1`, `analog_0`, `analog_1` in its capabilities) although the RG DS
  has two; ports that check this may hide right-stick options.
