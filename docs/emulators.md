# Emulators

DuoDeck ships RetroArch, DraStic, melonDS, PPSSPP and Azahar. GBA DS (Game Boy Advance on both screens), Dolphin
(GameCube, Wii) and Eden (Nintendo Switch) are optional installs. Each emulator and each game is an entry in Steam's
library, with Steam's controller layout; no emulator needs setup before the first game.

## Adding games

Put games in `~/Emulation/roms/<system>/` of the `steam` user. The folders are created the first time Steam starts, each
with a `_readme.txt` that lists the file types it takes (the complete list). Steam picks up new games at its next start
(or run `duodeck-ports-sync` while Steam is stopped).

| Folder | System | Emulator | Files |
| --- | --- | --- | --- |
| `nes` | NES | RetroArch (Nestopia) | `.nes .zip` |
| `snes` | Super Nintendo | RetroArch (Snes9x) | `.sfc .smc .zip` |
| `gb`, `gbc` | Game Boy, Game Boy Color | RetroArch (Gambatte) | `.gb .gbc .zip` |
| `gba` | Game Boy Advance | RetroArch (mGBA); GBA DS for the games it supports, once installed | `.gba .zip` |
| `nds` | Nintendo DS | DraStic; melonDS for `.dsi` and `.7z`, games with a GBA game beside them, and games set to it | `.nds .dsi .zip .7z` |
| `n3ds` | Nintendo 3DS | Azahar | `.3ds .3dsx .cci .cxi` |
| `psp` | PlayStation Portable | PPSSPP | `.iso .cso .chd .pbp`, or a homebrew folder with `EBOOT.PBP` |
| `psx` | PlayStation | RetroArch (SwanStation with a BIOS, PCSX ReARMed without) | `.cue .chd .pbp .m3u` |
| `megadrive`, `mastersystem`, `gamegear`, `segacd` | Sega | RetroArch (Genesis Plus GX) | `.md .bin .sms .gg .cue .chd` |
| `gc`, `wii` | GameCube, Wii | Dolphin, once installed | `.iso .rvz .gcz .wbfs .ciso .dol` |
| `switch` | Nintendo Switch | Eden, once installed | `.nsp .xci .nro .nso .nca .nsz .xcz` |

Multi-disc games: list the `.cue` files in an `.m3u`; Steam then shows one entry.

BIOS files go in `~/Emulation/bios/`; DuoDeck includes and downloads none. Mega-CD games need one, the PlayStation does
not (a BIOS such as `scph5501.bin` switches it from PCSX ReARMed to SwanStation, which draws on the GPU at twice the
resolution; `.ccd` images always use PCSX ReARMed). The folder's readme names the file. Eden reads Switch keys from
`~/Emulation/bios/switch` (`prod.keys`, `title.keys`) and firmware from `~/Emulation/bios/switch/firmware`; a `.zip` of
the firmware's `.nca` files in `bios/switch` is unpacked there when `firmware/` has none.

## In Steam

- Collection "Emulators": one entry per emulator, which opens its own menu.
- One collection per system ("Nintendo DS", "PlayStation Portable", ...): one entry per game, which starts it directly.
- Artwork comes from libretro: [libretro-database](https://github.com/libretro/libretro-database) names a game by file
  CRC32, product code (DS, 3DS, PSP) or file name, and
  [libretro-thumbnails](https://github.com/libretro-thumbnails) has the box art (portrait capsule), title screen (wide
  capsule) and gameplay screenshot (header). For DS and 3DS the wide pictures use the top screen. Images are cached in
  `~/.cache/duodeck/covers`.
- Steam's start never waits for artwork. A new game gets its entry at once with a placeholder; a background job at the
  lowest priority fetches and draws artwork, shown from Steam's next start (log: `~/.local/share/duodeck/ports-sync-art.log`).
  `duodeck-emulators covers` fetches all covers at once.
- Games the database does not know (most homebrew), and all games offline, get artwork made on the device: the icon and
  title inside the game file where the format has them (DS, 3DS, PSP, Switch `.nro`), otherwise a card with the title in
  the system's colour. Custom artwork set in Steam is kept.
- Removing a game file removes its entry at the next Steam start.

## Artwork from the web

For Steam's own library art (portrait capsule, wide capsule, hero, logo, icon), the artwork job asks per type, in this
order, and the first source with a picture of the right shape wins:

1. [SteamGridDB](https://www.steamgriddb.com) (your API key)
2. [ScreenScraper](https://www.screenscraper.fr) (your login; DuoDeck's developer ID is built into the image)
3. Steam's store, for ports and other games also sold there (no key). It is not asked for ROM-based systems and takes a
   game only when exactly one store app has the same title and is listed as a game; `SteamAppId.<title>=<id>` names the
   app otherwise.

Only an equal title matches ("Street Fighter II" is not "Street Fighter III"; an edition or disc tag makes a different
game; two games of one name at a source are no match). Types no source has come from libretro's covers and the
on-device artwork. Game titles go to all three services, ROM file names to ScreenScraper.

Settings are plain text in `~/.config/duodeck/artwork.conf` of the Steam user, created private on first use:

| Key | Value |
| --- | --- |
| `SteamGridDBKey` | API key from steamgriddb.com, Preferences, API |
| `ScreenScraperUser`, `ScreenScraperPass` | your own screenscraper.fr login |
| `ScreenScraperDevId`, `ScreenScraperDevPass` | not needed; set only to use a developer ID of your own |
| `SteamStore` | `on` (default) or `off` |
| `SteamAppId.<title>` | a Steam app id for that title instead of a store search |

The same keys can be set on the bottom screen's DuoDeck page ([bottom-screen.md](bottom-screen.md#artwork-from-the-web)).

- Downloads are kept in `~/.cache/duodeck/artwork/<source>/`. A game a source does not know (or knows in part) is asked
  again after 14 days. A rejected login, an exhausted ScreenScraper quota or three failures in a row stop that source
  for the run. With no settings only the Steam store is asked. Logins go only to their own service and only on API calls.
- Your own artwork is kept: Steam stores custom art under the same file names, and the job leaves a file alone when it no
  longer matches what the job wrote.

```
duodeck-artwork status [--json]   sources on, games with scraped artwork (never the values)
duodeck-artwork set KEY           one setting, the value read from standard input; empty clears it
duodeck-artwork fetch             run the artwork job now, in the background
duodeck-artwork clear [--misses]  forget the downloads, or only the games no source knew
duodeck-artwork path              the settings file
```

## Dual screen

Nintendo DS and 3DS games open with the top screen on the main display and the touch screen on the bottom display;
touches there go to the game.

- **DraStic** draws both screens into one window. DuoDeck starts it with `duodeck-drastic.so` (`packages/drastic`), which
  keeps the top screen in that window and shows the bottom one in a second window, `[w2] DraStic`, whose touches move
  the stylus. DraStic's menu (L3) stays on the main display and takes the controller only. The library also keeps
  DraStic's sound and frames when a game falls behind and stops its 3D threads from stalling. `threaded_3d` in
  `~/.config/drastic/config/drastic.cfg` is off: it shows each frame's 3D a frame late, so a game that swaps 3D between
  screens every frame shows them the wrong way round (about 4 % slower).
- **Other emulators** show their second screen in a window of their own. gamescope puts a window on the bottom display
  when its title is `[w2] ...` or contains "secondary", "sub", "bottom" or "screen 2" (`--secondary-title` in
  `duodeck-session`).
- **melonDS**: DS games start in DraStic. `duodeck-emulators config game_emulator.nds/<file> melonds` starts one game in
  melonDS (`default` goes back); `config system_emulator.nds melonds` all of them (for homebrew DraStic stops on).
  `.dsi` and `.7z` always start in melonDS. Homebrew that reads its own files (NitroFS, SD card) gets a virtual SD card
  from melonDS (`dldi.bin` in `~/.config/melonDS`); a game with DLDI's driver stub in its ARM9 code starts in melonDS
  automatically. For a GBA game in the DS's second slot, put the `.gba` next to the `.nds` with the same name; that DS
  game then starts in melonDS with it inserted.
- **GBA DS** ([kyannon/gba-ds](https://github.com/kyannon/gba-ds)) shows the game on the top screen and, for games it
  knows, a map, HUD or logo on the bottom. Once installed (`duodeck-emulators install gbads stable`), each GBA game
  starts in it if `gba-ds --supported` lists it, otherwise in RetroArch; `config system_emulator.gba retroarch` keeps
  all in RetroArch. It opens its second window only when SDL reports two displays, so DuoDeck starts it with
  `duodeck-sdl-second-display.so`, which reports a second display and titles that window `[w2] ...`.
- **Azahar** renders with Vulkan: Panfrost's OpenGL stops at 3.1 and Azahar needs 4.3, so DuoDeck starts it with
  `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1` (PanVK), as ROCKNIX does on this chip family. First-start settings follow
  ROCKNIX's: native resolution, SPIR-V shaders compiled in the background, shader JIT off. DuoDeck builds Azahar from
  its release source with one patch (`packages/azahar`): homebrew that switches the top screen to 800-pixel wide mode
  (`gfxSetWide`) is shown whole instead of stretched left half. A source build from the bottom-screen UI takes the patch
  from `/usr/share/duodeck/emulators/patches/azahar`.
- **melonDS** draws DS 3D with OpenGL at twice the DS resolution. It asks for OpenGL 3.2 and Panfrost offers 3.1, which
  covers what melonDS uses, so it starts with `MESA_GL_VERSION_OVERRIDE=3.2`. DuoDeck builds it from release source with
  patches (`packages/melonds`): changed-only texture uploads, both screens in one upload, 3D capture read back in the
  GPU's pixel order, no debug logging, and a JIT fix so homebrew built with current libnds (calico) starts (upstream
  wrote the stack pointer back after an `ldm sp!, {..., pc}^` mode switch, giving two white screens). Upstream falls back
  to the CPU renderer for good when it has no OpenGL context; DuoDeck's build shows an error and quits, and the first
  start after an update moves settings left on the CPU renderer back to OpenGL. melonDS waits for every 3D frame, so
  `duodeck-gpu-clock` keeps the GPU at its highest clock while it runs.

## Controls

Steam's default gamepad layout. Quit from the Steam menu (Exit game) or with the emulator's keys:

| Emulator | Quit | Save / load state | Menu |
| --- | --- | --- | --- |
| RetroArch | Select + Start | Select + R1 / Select + L1 | L3 + R3 |
| Azahar | Steam menu > Exit game | Select + R1 / Select + L1 | - |
| GBA DS | Select + Start | Select + R1 / Select + L1 | L3, or swipe up on the bottom screen |
| DraStic | Steam menu > Exit game | DraStic's menu | L3 |
| melonDS, PPSSPP, Dolphin, Eden | Steam menu > Exit game | emulator menu | - |

In Azahar and melonDS, R3 swaps the two screens. In DraStic, R3 swaps them and R2 fast-forwards.

Settings changed inside an emulator are kept: DuoDeck writes an emulator's settings only when they do not exist yet.
`duodeck-emulators reset-settings <emulator>` writes them again and keeps the old file as `.bak`.

## Saves

Saves stay in each emulator's own folder:

- RetroArch: `~/.config/retroarch/saves` and `states`
- melonDS: `~/.config/melonDS`; DS saves are `.sav` beside the `.nds`
- DraStic: `~/.config/drastic` (states, settings); its `backup/<game>.dsv` links to the same `.sav`, so a DS game keeps
  its progress in DraStic and melonDS
- PPSSPP: `~/.config/ppsspp/PSP/SAVEDATA`
- Azahar `~/.local/share/azahar-emu`, Dolphin `~/.local/share/dolphin-emu`, Eden `~/.local/share/eden`
- GBA DS: battery saves are RetroArch's mGBA `~/.config/retroarch/saves/mGBA/*.srm`, so progress carries over; states
  and menus in `~/.local/share/gba-ds`, settings in `~/.config/gba-ds/gba-ds.cfg`

## Updating emulators

`duodeck-emulators` installs and switches builds. Run it as root or `steam`:

```
duodeck-emulators overview              # each emulator: build in use, rollback build, newer release
duodeck-emulators available melonds     # releases that can be installed
duodeck-emulators install melonds latest
duodeck-emulators rollback melonds      # back to the older build used before
duodeck-emulators use melonds builtin   # back to the build DuoDeck shipped
duodeck-emulators config auto_update.melonds on
duodeck-emulators config channel.eden stable   # stable or nightly
duodeck-emulators config system_emulator.<system> <emulator>
duodeck-emulators config game_emulator.<system>/<file> <emulator>
duodeck-emulators cancel <job>          # stop an install started with --background
duodeck-emulators pack <emulator> <version> <folder>   # an installed build as an archive with sha256 (not published yet)
```

- Releases come from the emulator's official release page (GitHub; Eden's own server, `git.eden-emu.dev`). A release
  without a sha256 is refused. Eden publishes none, so DuoDeck's catalogue pins the sha256 of each Eden release it has
  checked. GBA DS's own update check is off. RetroArch and its cores update with DuoDeck.
- Only Eden has a nightly channel; `config channel.<emulator> stable|nightly` sets what `install <emulator> latest`, the
  bottom-screen page and automatic updates follow. Eden 0.2.1 crashes on more than one core, so Eden follows nightly by
  default: the nightly DuoDeck tested (GCC arm64 AppImage, pinned by sha256, moved forward by DuoDeck updates). Other
  nightlies from `git.eden-emu.dev/eden-ci/nightly` install by version (`install eden nightly-ef22d01ad2`), checked
  against the SHA-1 and length in the `.zsync` file beside each: that catches a damaged download, not who built it.
- Azahar, melonDS and Dolphin are built from source on the device (Azahar and Dolphin have no Linux arm64 releases;
  melonDS and Dolphin carry DuoDeck patches). A patch a newer release no longer needs or fits is left out; `build.json`
  in the build lists which went in (the Azahar wide-mode patch goes into every Azahar build). Azahar uses the release's
  source archive, checked against GitHub's sha256; melonDS and Dolphin a release tag whose commit matches the
  catalogue's pin (or GitHub's report for a newer tag).
- Source builds need compilers that are not in the image: as root, `duodeck-emulators build-tools azahar` (or `melonds`,
  `dolphin`). They run at the lowest CPU and disk priority, one compile job unless `config build_jobs N`, are the first
  process the kernel kills when memory runs out, and resume when the same install is run again. The built binary runs
  `--version` before it replaces the build in use. The update timer never starts a source build, only reports.
- Azahar also ships as a system package; `use azahar builtin` goes back to it.
- An installed build is checked before use: all its libraries must be found. Each emulator keeps the build in use and
  the one before; the build DuoDeck shipped is never removed.
- With automatic updates on, `duodeck-emulators-update.timer` installs new releases daily and skips a running emulator.
  Steam entries start the current build, so switching needs no Steam restart.

Installed builds are under `~/.local/share/duodeck/emulators`; source builds work in its `build` folder and remove it
when done. The bottom screen's DuoDeck page does all of this by touch ([Emulators](bottom-screen.md#emulators)); it also
holds the [power profiles](bottom-screen.md#power-profile).

## Performance notes

Changes were kept only if they beat the run-to-run spread on the device (same game and scene, alternating runs). These
did not: Dolphin or Azahar built for the Cortex-A55 (20.33 against 20.39 fps; 49.7 against 50.0 fps), holding
`/dev/cpu_dma_latency` at 0, a per-system CPU floor (the governor is already `performance` at the top clock), transparent
huge pages, OpenGL ES instead of Vulkan in Dolphin, pinning its CPU thread, Dolphin master and `JITFollowBranch = False`.

Dolphin 2609b, GameCube games, emulated vblanks per s (60 is full speed):

- A platformer's title screen (GPU vertex/tiler bound) went from 29.7 to 51.3. PanVK finds each indexed draw's vertex range
  with GPU jobs; Mesa patch `0011`'s driconf option `pan_host_index_range` reads it on the CPU instead, set for Dolphin by
  `/usr/share/drirc.d/10-duodeck-panvk.conf` (vertex/tiler slot 98 % to 17 % busy).
- `CPUCull = True` in `GFX.ini` alone: 29.7 to 36.5, same picture. Settings are copied on first start only, so an existing
  setup gets it from Reset settings.
- An action-adventure's title screen (fragment bound) 29.5 to 30.6.
- A racing intro (CPU thread bound) went from 19.2 to 24.1 with DuoDeck's JIT patches (16.7 to 20.7 in the Balanced
  profile); the CPU thread's share of cycles spent waiting for instructions fell from 43 % to 29 %. Blocks now end where
  another block starts, instead of each branch target copying the rest of its function, and quantized paired-single
  loads and stores share their dispatch code. The two title screens above change by under 2 %.
- `SyncOnSkipIdle = False` brings both GPU-bound scenes to full speed and the racing intro from 30 % to 76 %, but games then
  draw every other vblank (27-33 fps shown) and Dolphin rates it risky, so it stays on. To turn it off for one game, add
  it under `[Core]` in the game's Properties > Game Config > Editor; for all, edit `~/.config/dolphin-emu/Dolphin.ini`.

Known limits:

- RetroArch 1.22.2 bundles rcheevos 12.1.0; the fix for long achievement-condition chains is in 12.2.0, and Arch's package
  is the newest release.
- No N64 system: Mupen64Plus-Next (OpenGL ES 3, aarch64 dynarec) starts on the Mali-G52, but the dynarec stopped ("branch
  at end of block with no delay slot") on the only test ROMs available (homebrew). Arch Linux ARM's package opens no window.

## Credits

- [Armada](https://github.com/armada-os/armada) (GPL-2.0-or-later): the Azahar controller shortcuts, melonDS's
  swap-screens shortcut, resetting settings with a `.bak` copy, and refusing downloads that are not HTTPS.
- [ROCKNIX](https://github.com/ROCKNIX/distribution) (GPL-2.0): Azahar's renderer settings for Mali GPUs on PanVK
  (Vulkan, no shader JIT, SPIR-V without the optimizer), which Armada's Azahar settings also come from.
- [SuperDrastic](https://github.com/JorreFog/SuperDrastic) (MIT): how `duodeck-drastic.so` splits DraStic's two screens
  into two windows and turns touches on the bottom one into the stylus.
- [ROCKNIX packages](https://github.com/ROCKNIX/packages): the DraStic copy DuoDeck installs, pinned by checksum.
- [GBA DS](https://github.com/kyannon/gba-ds) (GPL-3.0): the two-screen Game Boy Advance emulator, and the example of
  starting only the games it supports in it and the rest in RetroArch (its `banana-play.sh`).
- [SteamGridDB](https://www.steamgriddb.com), [ScreenScraper](https://www.screenscraper.fr) and Steam's store: the
  artwork under "Artwork from the web", fetched with the user's own keys and logins.
- [libretro-thumbnails](https://github.com/libretro-thumbnails) and
  [libretro-database](https://github.com/libretro/libretro-database): game covers and the names and checksums used to
  find them.
