# Emulators

DuoDeck ships RetroArch, DraStic, melonDS, PPSSPP and Azahar. GBA DS (Game Boy Advance on both screens) is an optional
install, as are Dolphin (GameCube, Wii) and Eden (Nintendo Switch).
Each emulator and each game is an entry in Steam's library. Steam's controller layout works as it is; no emulator
needs setup before the first game.

## Adding games

Put games in `~/Emulation/roms/<system>/` of the `steam` user (`/home/steam/Emulation/roms/...`). The folders are
created the first time Steam starts, each with a `_readme.txt` that lists the file types it takes. Steam picks up
new games the next time it starts (or run `duodeck-ports-sync` while Steam is stopped).

| Folder | System | Emulator | Files |
| --- | --- | --- | --- |
| `nes` | NES | RetroArch (Nestopia) | `.nes .zip` |
| `snes` | Super Nintendo | RetroArch (Snes9x) | `.sfc .smc .zip` |
| `gb`, `gbc` | Game Boy, Game Boy Color | RetroArch (Gambatte) | `.gb .gbc .zip` |
| `gba` | Game Boy Advance | RetroArch (mGBA); GBA DS for the games it supports, once installed | `.gba .zip` |
| `nds` | Nintendo DS | DraStic; melonDS for `.dsi` and `.7z` files, games with a GBA game beside them, and games set to it | `.nds .dsi .zip .7z` |
| `n3ds` | Nintendo 3DS | Azahar | `.3ds .3dsx .cci .cxi` |
| `psp` | PlayStation Portable | PPSSPP | `.iso .cso .chd .pbp`, or a homebrew folder with `EBOOT.PBP` |
| `psx` | PlayStation | RetroArch (SwanStation with a BIOS, PCSX ReARMed without) | `.cue .chd .pbp .m3u` |
| `megadrive`, `mastersystem`, `gamegear`, `segacd` | Sega | RetroArch (Genesis Plus GX) | `.md .bin .sms .gg .cue .chd` |
| `gc`, `wii` | GameCube, Wii | Dolphin, once installed | `.iso .rvz .gcz .wbfs .ciso .dol` |
| `switch` | Nintendo Switch | Eden, once installed | `.nsp .xci .nro .nso .nca .nsz .xcz` |

The `_readme.txt` in each folder is the complete list. Multi-disc games: list the `.cue` files in an `.m3u`; Steam
then shows one entry for the game.

BIOS files go in `~/Emulation/bios/`. DuoDeck does not include or download any. Mega-CD games need
one; for the PlayStation it is optional. The readme of those folders names the file. Eden reads its Switch keys
from `~/Emulation/bios/switch` (`prod.keys`, `title.keys`) and the firmware from `~/Emulation/bios/switch/firmware`.
A `.zip` of the firmware's `.nca` files, with any name, can lie in `~/Emulation/bios/switch` instead: when `firmware/` has no
`.nca` file, Eden's launcher unpacks the zip into it and leaves the zip where it is.

## In Steam

- Collection "Emulators": one entry per emulator, which opens its own menu.
- One collection per system ("Nintendo DS", "PlayStation Portable", ...): one entry per game, which starts the game
  directly.
- Game artwork comes from the libretro project. Its database
  ([libretro-database](https://github.com/libretro/libretro-database)) names the game by the file's CRC32, by the
  product code in the file (DS, 3DS, PSP) or by its file name, and
  [libretro-thumbnails](https://github.com/libretro-thumbnails) has the box art (portrait capsule), title screen (wide
  capsule) and a gameplay screenshot (page header) under that name. For DS and 3DS games, whose screenshots show
  both screens, the wide pictures use the top screen. Images are cached in `~/.cache/duodeck/covers`.
- Steam's start never waits for artwork. A new game gets its entry at once with Steam's placeholder; a background job
  at the lowest CPU and disk priority then fetches the covers and draws the artwork, which Steam shows from its next
  start. Its log is `~/.local/share/duodeck/ports-sync-art.log`. `duodeck-emulators covers` fetches all covers at
  once.
- Games the database does not know (most homebrew), and all games while offline, get artwork made on the device: the
  icon and title inside the game file where the format has them (DS, 3DS, PSP, Switch homebrew `.nro`), otherwise a card with the title in
  the system's colour. Custom artwork set in Steam is kept.
- Removing a game file removes its entry at the next Steam start.

## Artwork from the web

Beyond libretro's covers, the artwork job looks for pictures made for Steam's own library, per game and per type:
portrait capsule, wide capsule, hero (page header), logo and icon. For each type the first source that has a picture
of the right shape wins, in this order:

1. [SteamGridDB](https://www.steamgriddb.com) (needs your API key)
2. [ScreenScraper](https://www.screenscraper.fr) (needs your login; DuoDeck's own developer ID is built into the image)
3. Steam's own store, for ports and other games that are also sold there (no key). It is not asked for ROM-based
   systems, and it takes a game only when exactly one store app has the same title and the store lists it as a game. For any
   other title, `SteamAppId.<title>=<id>` in the settings names the store app to use.

Only an equal title matches in every source: "Street Fighter II" is not "Street Fighter III", and an edition or disc tag
in a title makes it a different game. Two games of one name at a source are no match.

Any type no scraped source has is filled by libretro's covers and the artwork made on the device. Game titles go to
the three services, and ROM file names go to ScreenScraper.

**Settings** are plain text in `~/.config/duodeck/artwork.conf` of the Steam user, created private with comments on
first use (`duodeck-artwork path`). One `Key=value` per line:

| Key | Value |
| --- | --- |
| `SteamGridDBKey` | API key from steamgriddb.com, Preferences, API |
| `ScreenScraperUser`, `ScreenScraperPass` | your own screenscraper.fr login |
| `ScreenScraperDevId`, `ScreenScraperDevPass` | not needed: DuoDeck's developer ID comes with the image. Set only to use a developer ID of your own |
| `SteamStore` | `on` (default) or `off` |
| `SteamAppId.<title>` | a Steam app id to use for that title instead of searching the store |

The same keys can be set on the bottom screen, DuoDeck page, "Artwork from the web". The page shows which sources are
on and never shows a value; saving an empty field clears the setting.

**Never fetched twice.** Downloads are kept in `~/.cache/duodeck/artwork/<source>/`. A game a source does not know is
remembered for 14 days, and a game a source knows only in part is asked again after the same time. A rejected login, an
exhausted ScreenScraper quota or a service that fails three times in a row stops that source for the rest of the run;
none of it stops the others. With no settings the job asks only the Steam store, which is on
by default; `SteamStore=off` turns it off. Login values are only sent to the service they belong to, and only on its API
calls, never with a picture download.

**Your own artwork is kept.** Steam keeps custom artwork under the same file names. The job records what it wrote and
leaves a file alone when it no longer matches.

**Commands**

```
duodeck-artwork status [--json]   sources on, games with scraped artwork (never the values)
duodeck-artwork set KEY           one setting, the value read from standard input; empty clears it
duodeck-artwork fetch             run the artwork job now, in the background
duodeck-artwork clear [--misses]  forget the downloads, or only the games no source knew
duodeck-artwork path              the settings file
```

Steam shows new artwork from its next start. The job's log is `~/.local/share/duodeck/ports-sync-art.log`.

## Dual screen

Nintendo DS games open with the top screen on the main display and the touch screen on the bottom display; touches
on the bottom display go to the game. Nintendo 3DS games do the same in Azahar.

DraStic draws both DS screens into one window. DuoDeck starts it with `duodeck-drastic.so` (`packages/drastic`),
which leaves the top screen in that window and shows the bottom screen in a second one, `[w2] DraStic`; touches on
it move DraStic's stylus. DraStic's own menu (L3) stays on the main display and takes the controller only. The same
library keeps DraStic's sound and frames even when a game falls behind, and stops its 3D threads from stalling.
DraStic's threaded 3D (`threaded_3d` in `~/.config/drastic/config/drastic.cfg`) is off: it shows each frame's 3D a
frame late, so a game that draws 3D on both screens, swapping them every frame, shows them the wrong way round. It
is about 4% faster in such a game.

An emulator shows its second screen in a window of its own. Gamescope puts a window on the bottom display when its
title marks it as the second screen: `[w2] ...` (melonDS's second window) or a title with "secondary", "sub",
"bottom" or "screen 2" (`--secondary-title` in `duodeck-session`). Touches on the bottom display go to that window.

- DS games start in DraStic. `duodeck-emulators config game_emulator.nds/<file> melonds` starts one game in melonDS
  instead (`default` goes back), and `config system_emulator.nds melonds` all of them; for example for homebrew that
  DraStic stops on. DSiWare (`.dsi`) and `.7z` files always start in melonDS.
- Nintendo DS homebrew that reads its own files (NitroFS or the SD card) gets a virtual SD card from melonDS with the
  game on it (`dldi.bin` in `~/.config/melonDS`). Commercial games never see it. A game with DLDI's driver stub in
  its ARM9 code starts in melonDS on its own; DraStic has no SD card for it.
- A Game Boy Advance game in the DS's second slot: put the `.gba` next to the `.nds` with the same name
  (`Game.nds` and `Game.gba`). That DS game then starts in melonDS with it inserted, for the DS games that use one.
- [GBA DS](https://github.com/kyannon/gba-ds) plays Game Boy Advance games with the game on the top screen and, for
  the games it knows, a live map, the game's HUD or its logo on the bottom screen. Once installed
  (`duodeck-emulators install gbads stable`), each Game Boy Advance game starts in GBA DS if GBA DS supports it
  (`gba-ds --supported`) and in RetroArch otherwise; `duodeck-emulators config system_emulator.gba retroarch`
  keeps all of them in RetroArch. GBA DS opens its second window only when SDL reports two displays, and Xwayland
  under gamescope has one, so DuoDeck starts it with `duodeck-sdl-second-display.so`, which reports a second display
  and titles the window on it `[w2] ...`.

Azahar renders with Vulkan. Panfrost's OpenGL stops at version 3.1 and Azahar needs 4.3, so DuoDeck starts Azahar with
`PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1`, which makes Mesa offer its Vulkan driver (PanVK) on this GPU, as ROCKNIX does on
the same chip family. The settings DuoDeck writes for a first start follow ROCKNIX's: native resolution, SPIR-V shaders
compiled in the background, the shader JIT off. DuoDeck builds Azahar from its release source with one patch
(`packages/azahar`): homebrew that switches the top screen to its 800-pixel-wide mode (`gfxSetWide`) is shown whole;
upstream Azahar shows only the left half of it, stretched to the full width. The package installs the patch to
`/usr/share/duodeck/emulators/patches/azahar`, which is also where a source build from the bottom-screen UI takes it
from, so a newer Azahar built on the device carries it too.

melonDS draws DS 3D with OpenGL at twice the DS resolution and shows both screens with OpenGL. It asks for OpenGL 3.2
and Panfrost offers 3.1, which has everything melonDS uses, so DuoDeck starts it with `MESA_GL_VERSION_OVERRIDE=3.2`.
DuoDeck builds melonDS from its release source with a few patches (`packages/melonds`): texture memory goes to the GPU
only when it changed, both screens go up in one upload, the 3D frame a game captures is read back in the GPU's own
pixel order, and debug messages from the emulated console stay out of the log. A fix in the JIT makes homebrew built
with current devkitPro libnds (calico) start: when it returns from an interrupt with `ldm sp!, {..., pc}^`, upstream's
JIT writes the stack pointer back after switching modes, so the interrupted code gets a wrong stack and the game shows
two white screens. Upstream melonDS switches itself to its
CPU renderer for good when it cannot get an OpenGL context; DuoDeck's build shows an error and quits instead, and the
first start after an update moves settings left on the CPU renderer back to OpenGL. The emulation waits for every 3D
frame that the GPU draws, so while melonDS runs the GPU stays at its highest clock (`duodeck-gpu-clock`); the clock
governor would otherwise keep it low, as the GPU is idle for much of each frame.

The PlayStation runs in SwanStation, which draws on the GPU (OpenGL, twice the PlayStation's resolution), when a
PlayStation BIOS is in `~/Emulation/bios` (for example `scph5501.bin`). Without one, and for CloneCD (`.ccd`) images,
which SwanStation does not read, it runs in PCSX ReARMed, which draws on the CPU and needs no BIOS.

## Controls

Steam's default gamepad layout. Quit a game from the Steam menu (Exit game), or with the emulator's keys:

| Emulator | Quit | Save / load state | Menu |
| --- | --- | --- | --- |
| RetroArch | Select + Start | Select + R1 / Select + L1 | L3 + R3 |
| Azahar | Steam menu > Exit game | Select + R1 / Select + L1 | - |
| GBA DS | Select + Start | Select + R1 / Select + L1 | L3, or swipe up on the bottom screen |
| DraStic | Steam menu > Exit game | DraStic's menu | L3 |
| melonDS, PPSSPP, Dolphin, Eden | Steam menu > Exit game | emulator menu | - |

In Azahar and melonDS, R3 swaps the two screens. In DraStic, R3 swaps them and R2 fast-forwards.

Settings changed inside an emulator are kept. DuoDeck only writes an emulator's settings when they do not exist yet.
`duodeck-emulators reset-settings <emulator>` writes DuoDeck's settings again and keeps the old file next to it
as `.bak`.

## Saves

Saves stay in each emulator's own folder: `~/.config/retroarch/saves` and `states`, `~/.config/melonDS` (next to the
game for DS saves: `.sav` beside the `.nds`), `~/.config/drastic` (states and settings; its in-game save
`backup/<game>.dsv` is a link to the same `.sav`, so a DS game keeps its progress in DraStic and melonDS),
`~/.config/ppsspp/PSP/SAVEDATA`, `~/.local/share/azahar-emu`, `~/.local/share/dolphin-emu`, `~/.local/share/eden`. GBA DS reads and
writes the same battery saves as RetroArch's mGBA (`~/.config/retroarch/saves/mGBA/*.srm`), so a game keeps its
progress in either; its states and menu settings are in `~/.local/share/gba-ds` and its settings file is
`~/.config/gba-ds/gba-ds.cfg`.

## Updating emulators

`duodeck-emulators` installs and switches emulator builds. Run it as root or as `steam`:

```
duodeck-emulators overview              # each emulator: build in use, rollback build, newer release
duodeck-emulators available melonds     # releases that can be installed
duodeck-emulators install melonds latest
duodeck-emulators rollback melonds      # back to the older build used before
duodeck-emulators use melonds builtin   # back to the build DuoDeck shipped
duodeck-emulators config auto_update.melonds on
duodeck-emulators config channel.eden stable   # stable or nightly (default: the catalogue's)
```

- Releases come from the emulator's official release page: GitHub (PPSSPP, GBA DS) or, for Eden, the project's own
  server, `git.eden-emu.dev`. A release without a sha256 is refused. Eden publishes none, so DuoDeck's catalogue pins
  the sha256 of each Eden release it has checked; a newer stable release is installable once the catalogue names it.
  GBA DS's own update check is off; DuoDeck installs its releases. RetroArch and its cores come with DuoDeck's
  system packages and update with DuoDeck.
- An emulator can have a nightly channel next to its releases; only Eden does (the others publish no Linux arm64
  nightlies). `config channel.<emulator> stable|nightly` chooses what `install <emulator> latest`, the bottom-screen
  page and automatic updates follow. Eden's 0.2.1 release crashes on more than one core, so Eden follows the
  nightly channel by default: the nightly DuoDeck tested, GCC arm64 AppImage, pinned by sha256 in the catalogue,
  which a DuoDeck update moves forward. The nightlies named in the release notes of `git.eden-emu.dev/eden-ci/nightly`
  (files on `nightly.eden-emu.dev`) are listed by `available` and installed by version, for example
  `install eden nightly-ef22d01ad2`. Upstream publishes no checksum for them but the SHA-1 and length in the `.zsync`
  file beside each one, which DuoDeck checks: that catches a damaged download, it does not prove who built it.
- Azahar, melonDS and Dolphin are built from the project's own source on the device: Azahar and Dolphin have no Linux
  arm64 releases, and DuoDeck's melonDS carries patches. A DuoDeck patch that a newer melonDS no longer needs, or that
  no longer fits, is left out; the build's `build.json` lists which went in. DuoDeck's Azahar patch (the top screen's
  wide mode) goes into every Azahar source build; `build.json` shows whether it did. Azahar uses the source archive
  attached to its GitHub release, checked against its sha256 that GitHub publishes for it. melonDS and Dolphin use a
  release tag from their git repository; the clone must check out the commit pinned in DuoDeck's catalogue, or for a
  newer tag the commit GitHub reports for that tag.
- The update timer never starts a source build. It reports the newer version, and the build starts when you
  install it.
- A source build needs the compiler and build tools. They are not in the image. Install them once as root:
  `duodeck-emulators build-tools azahar` (or `melonds`, `dolphin`).
- A source build runs at the lowest CPU and disk priority, one compile job at a time unless
  `duodeck-emulators config build_jobs N` says otherwise, and is the first process the kernel stops if memory
  runs out. If it is interrupted, running the same install again continues where it stopped. The build is
  started with `--version` before it replaces the build in use.
- Azahar also ships with the image as a system package; `use azahar builtin` goes back to it.
- An installed build is checked before use: its libraries must all be found on DuoDeck.
- Each emulator keeps the build in use and the one before it. The build DuoDeck shipped is never removed.
- With automatic updates on, a daily timer (`duodeck-emulators-update.timer`) installs new releases. It skips an
  emulator that is running.
- Steam entries start whichever build is current, so switching needs no Steam restart.
- `duodeck-emulators config system_emulator.<system> <emulator>` changes the emulator a system uses, and
  `config game_emulator.<system>/<file> <emulator>` the one a single game uses.

Builds a user installs are under `~/.local/share/duodeck/emulators`. Source builds work in
`~/.local/share/duodeck/emulators/build` and remove it when they finish.

`duodeck-emulators pack <emulator> <version> <folder>` writes an installed build as an archive with its
sha256, the format a DuoDeck release asset would use. DuoDeck does not publish such archives yet.

`duodeck-emulators cancel <job>` stops an install started with `--background`.

The bottom screen's DuoDeck page does all of this by touch (`duodeck-emulators --json overview`, `install ... --background`,
`status`, `cancel`, `rollback` and `config auto_update.<emulator>`): see
[Bottom screen companion](bottom-screen.md#emulators). It also holds the power profiles, which cap the CPU and GPU clocks
(`duodeck-power`, [Power profile](bottom-screen.md#power-profile)); `duodeck-gpu-clock`, which holds the GPU's lowest clock for
melonDS, holds it at the highest clock the profile allows.

## Performance notes

Measured on the device with the same game and scene for each pair of builds, runs alternated. A change is kept only if
it beats the run-to-run spread. None of these beat it, so the builds and the launch layer are unchanged: Dolphin built
for the Cortex-A55 (20.33 against 20.39 fps), Azahar built with `-mcpu=cortex-a55` and LTO (49.7 against 50.0 fps), and
holding `/dev/cpu_dma_latency` at 0 while melonDS or Dolphin runs.

Dolphin 2609b on GameCube games, in emulated vblanks per second over the same stretch of each game (60 is full
speed), mean of three alternated runs with the spread in brackets:

| Scene | Bound by | Before | After |
| --- | --- | --- | --- |
| A platformer's title screen | GPU vertex/tiler work | 29.7 (0.5) | 51.3 (0.5) |
| An action-adventure's title screen | GPU fragment work | 29.5 (0.4) | 30.6 (0.1) |
| A racing game's intro | Dolphin's CPU thread | 19.2 (0.3) | 19.2 (0.2); with both changes 19.4 against 19.1 (2 pairs) |

- PanVK finds the vertex range of every indexed draw with jobs on the GPU's vertex/tiler slot. Mesa patch `0011`'s
  driconf option `pan_host_index_range` reads it on the CPU instead, and `/usr/share/drirc.d/10-duodeck-panvk.conf`
  sets it for Dolphin too: Dolphin writes index data with the CPU before it records the draw. On the
  platformer the vertex/tiler slot went from 98 % to 17 % busy.
- `CPUCull = True` in Dolphin's `GFX.ini` drops draws whose vertices are all culled before they reach the GPU, with
  no change to the picture: 29.7 to 36.5 on its own on the platformer. Settings are copied on first start only, so
  an existing Dolphin setup gets it from Reset settings.
- Not kept: OpenGL ES instead of Vulkan (31.3 on the platformer, 26.6 on the action-adventure: Panfrost's GL driver
  then holds the video thread at 77 %), pinning the CPU thread to its own core (17.2 against 18.3), transparent huge
  pages (TLB walks are under 1 % of the misses), Dolphin master (18.6 against 18.3) and `JITFollowBranch = False`
  (5 % fewer CPU-thread cycles, inside the run-to-run spread).
- The CPU thread spends 43 % of its cycles waiting for instructions: the JIT's code does not fit the 32 KB
  instruction cache or the 512 KB shared L3, and most of its DRAM reads are instruction fetches.
- `SyncOnSkipIdle = False` brings both GPU-bound scenes to full speed and the racing intro from 30 % to 76 %, but
  the games then draw every other vblank (27 to 33 fps shown) and Dolphin rates it as risky for stability, so it
  stays on. Dolphin's desktop interface has no switch for it. To turn it off for one game, open the game's
  Properties > Game Config > Editor in Dolphin and add `SyncOnSkipIdle = False` under `[Core]`; for every game, change the line in
  `~/.config/dolphin-emu/Dolphin.ini`.

- Dolphin's CMake appends `-march=armv8-a+crc` after the flags it is given, so `-mcpu=cortex-a55` alone only
  changes instruction scheduling. The ISA needs `-DFLAG_C_HAVE_ARCH_ARMV8=OFF -DFLAG_CXX_HAVE_ARCH_ARMV8=OFF`
  and the `-march` flag in `CMAKE_C_FLAGS_RELEASE` and `CMAKE_CXX_FLAGS_RELEASE`. Dolphin's CPU thread stays at
  84 % either way, so the compiler is not the limit.
- The CPU governor is already `performance` at the top clock on all cores, so a per-system CPU floor changes
  nothing.
- PCSX ReARMed already renders on its own thread (`gpu_thread_rendering` is `auto`), and PS1 holds 60 fps with
  the main thread at about 21 %.
- RetroArch 1.22.2 bundles rcheevos 12.1.0; the fix for long achievement-condition chains is in 12.2.0. The
  Arch package is the newest release, so this waits for upstream.
- Mupen64Plus-Next built for OpenGL ES 3 with the aarch64 dynarec starts on Mali-G52 under RetroArch's `gl`
  driver, but the dynarec stopped ("branch at end of block with no delay slot") on the only N64 test ROMs
  available, homebrew ones, so there is no N64 system yet. Arch Linux ARM's package does not open a window.

## Credits

- [Armada](https://github.com/armada-os/armada) (GPL-2.0-or-later): the Azahar controller shortcuts, melonDS's
  swap-screens shortcut, resetting settings with a `.bak` copy, and refusing downloads that are not HTTPS.
- [ROCKNIX](https://github.com/ROCKNIX/distribution) (GPL-2.0): Azahar's renderer settings for Mali GPUs on
  PanVK (Vulkan, no shader JIT, SPIR-V without the optimizer), which Armada's Azahar settings also come from.
- [SuperDrastic](https://github.com/JorreFog/SuperDrastic) (MIT): how `duodeck-drastic.so` splits DraStic's two
  screens into two windows and turns touches on the bottom one into the stylus.
- [ROCKNIX packages](https://github.com/ROCKNIX/packages): the DraStic copy DuoDeck installs, pinned by checksum.
- [GBA DS](https://github.com/kyannon/gba-ds) (GPL-3.0): the two-screen Game Boy Advance emulator, and the
  example of starting only the games it supports in it and the rest in RetroArch (its `banana-play.sh`).
- [SteamGridDB](https://www.steamgriddb.com), [ScreenScraper](https://www.screenscraper.fr) and Steam's store: the
  artwork described under "Artwork from the web", fetched with the user's own keys and logins.
- [libretro-thumbnails](https://github.com/libretro-thumbnails) and
  [libretro-database](https://github.com/libretro/libretro-database): game covers and the names and checksums used
  to find them.
