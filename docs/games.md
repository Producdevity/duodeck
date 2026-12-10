# Running games

What was tried on the RG DS with a signed-in Steam. Anything not listed here is untested. Frame rates are at 640x480
output unless noted.

## Windows games

Windows games get **Proton 11.0-3 (DuoDeck)** when their download starts (`protondefault` in
[steam-ui-gpu.md](steam-ui-gpu.md)), and at each Steam start for those already installed: Valve's Proton 11.0 ARM64 with four patches
and Sarek's Direct3D 10/11 DLLs ([packages/duodeck-proton](../packages/duodeck-proton/README.md)). Games with a Linux
build, and any game with a tool already chosen, are left alone; pick another tool under Compatibility to override. The
games here were run with it, or with Valve's Proton 11.0 (ARM64) for the numbers that say so. Valve's default, x86-64
Proton under FEX, is untested with DuoDeck's x86 system. Do not set a tool for all games (Settings > Compatibility >
Enable Steam Play for all other titles): Steam then installs the Windows version of games that also have a Linux one, and
on this device it removed the Linux files of Half-Life and Steam's Linux runtimes.

Before every start of a Windows game with install scripts (most have the Visual C++ redistributable), Steam runs
`iscriptevaluator.exe` through Proton. It starts Wine, finds every step already done and exits, and Steam keeps no
record of that. DuoDeck skips the run when the prefix's registry shows every step as done: `duodeck-steam` copies
`/usr/lib/duodeck/proton/user_settings.py` into each Steam- and `duodeck-components`-installed Proton folder (DuoDeck's
own links to it) and Proton loads it at start-up. A `user_settings.py` of your own is left alone. A new or changed step,
or a kind of step the check does not know, still runs the evaluator. `PROTON_SKIP_DONE_INSTALLSCRIPTS=0` in
`session.conf` turns the skip off. Balatro reaches its first frame about 17 s sooner with the skip (54 s to 38 s).

Proton only loads that file inside a container of Steam's runtime that pressure-vessel first sets up for the
evaluator, so a skipped run still took about 13 s. `duodeck-steam` also adds a few lines to the runtime's
`_v2-entry-point`, again after Steam updates the runtime, that run the same check before the container: about 1 s.
Balatro's Play to first frame drops by 6-7 s with them (40.3 to 34.5 s with cold file caches, 36.1 to 28.6 s warm).

Stock Proton copies Steam's client DLLs and its Direct3D DLLs into the prefix again at every start, about 115 MB. The SD
card needs 15-25 s to write that back while the game starts, and a game's own writes can wait seconds for an ext4
journal commit queued behind it. DuoDeck's Proton leaves a copy in place when its size and modification time match the
source. In a 32-bit Direct3D 9 test the longest frame fell from 1.3-8.3 s to 68-128 ms, and data written in the first
minute from about 105 MB to 28-36 MB, mostly FEX's code cache and the prefix's `system.reg`.

With the copies rewritten, 2 of 10 starts of the same test hung until killed: a thread had waited 6-7 s for the ext4
journal while wineserver read its memory through ptrace, which gives up after 3 s and leaves the game's threads stopped.
The kernel now has `CONFIG_CROSS_MEMORY_ATTACH`: 0 of 10 starts hung.

Balatro, Play to first frame: 28.6 s with warm file caches, 34.5 s with cold ones and about 36 s as the first start
after a reboot. Of the warm start, about 3 s are Steam's launch tasks, 6-10 s pressure-vessel's container, 8-12 s
Proton, Wine's services and the prefix, and 7-8 s the game to its first frame. Reading the last start's files back into
memory after a reboot did not shorten the first start.

pressure-vessel makes a hard-link copy of its runtime for each start and, before the game starts, deletes the copies
older starts left. duodeck-steam turns that deletion off in each runtime's `run` script and `/usr/lib/duodeck/game-launch`
deletes unused copies once no game runs: cold Balatro starts went from 38.0 to 35.9 s (medians of 6). On Play,
game-launch also asks the kernel at idle I/O priority for the file pages the game's last start read, so the card reads
them in large requests ahead of the start (`LAUNCH_PREFETCH` in `/etc/duodeck/session.conf`): cold Balatro starts
went from 35.3 to 31.2 s (means of 4). It notes what a game read on its first start, and again after one of its
program files changed, once the first frame is up; a game's first start therefore gains nothing. Of root-owned files,
such as a compatibility tool in `/usr`, it can only note the pages the game's processes map, not those they read.

- **Xalia** lets a gamepad drive the windows of Windows launchers (Hotline Miami's, for example), so it stays on. A game
  without a launcher window starts about 3 s sooner with `PROTON_USE_XALIA=0 %command%` (8 pairs, faster in 7).

## Direct3D 10 and 11 games (DXVK-Sarek)

WineD3D cannot run Direct3D 10 or 11 on this GPU: its OpenGL renderer needs GLSL 1.50 for shader model 4 and Panfrost
has 1.40, so it stops at feature level 9_3 and `CreateVertexShader` fails ([panvk-dxvk.md](panvk-dxvk.md)). DXVK-Sarek
1.14.1 runs them. DuoDeck's Proton ([packages/duodeck-proton](../packages/duodeck-proton/README.md)) runs Direct3D 8 and
9 on WineD3D and 10 and 11 on Sarek with no launch option: its DXVK folder holds Sarek's `d3d11`, `d3d10core` and
`dxgi`, and `PROTON_USE_WINED3D9=1`, which the tool defaults to through `user_settings.py`, keeps `d3d8` and `d3d9` on
Wine's own, so Wine's `d3d10.dll` calls Sarek's `d3d10core`.

- `PROTON_USE_WINED3D=1 %command%` puts everything on WineD3D. `PROTON_USE_WINED3D9=0` does not put Direct3D 8 and 9 on
  Sarek: the DXVK folder holds Valve's `d3d8` and `d3d9`, which find no GPU here. `duodeck-sarek %command%` does (below).
- Any other Proton build (Valve's, GE-Proton) gets `PROTON_USE_WINED3D=1` from the same file, because its DXVK finds no
  usable GPU here: Direct3D 10 and 11 games need DuoDeck's Proton.
- DREDGE crashed in Sarek's `dxgi.dll` while creating its device with `DXVK_LOG_LEVEL=info`, `DXVK_LOG_PATH` and the HUD
  set; Proton's default is `none`.

Wine's wait for `explorer.exe` (`NtUserWaitForInputIdle`) is 60 s instead of 10 s and wineserver gives a program's unix
process 4 s instead of 0.5 s to exit before `SIGKILL` (Wine patches in the same package), because both failed with 32-bit
programs while another job read large files from the card: with the stock limits one start in five came up without a
display driver, and 7 of 12 normal exits returned 247 (0 of 9 with 4 s).

Sarek is shipped in `/usr/share/duodeck/dxvk-sarek`, built by `tools/build-d3dtests.sh`: ARM64EC with llvm-mingw, so
64-bit games run it natively, and i386 and x86-64 with mingw-w64 gcc. It includes `d3d10core` and `d3d8` and carries two
patches: no geometry shader in Sarek's own blit passes, and DXVK's `__cdecl` fix for `__wine_dbg_output` (DXVK
`9077e52`). The 32-bit llvm-mingw build hung at its first log line under FEX; the gcc build with the patch logs
normally.

Test programs from `tools/d3dtest` on the default path: D3D11 x64 42.5 fps and 32-bit 42.7 fps (127 DXVK log lines), D3D10
x64 39.8 fps, D3D9 32-bit 53.0 fps on WineD3D. DREDGE (Unity, Direct3D 11, 64-bit) with empty launch options reaches its
title menu within 5 minutes of the start, including the prefix update, at feature level 11.1, saves unchanged. BALLxPIT
(Unity, Direct3D 11) does the same: 12.8 fps in the menu, the fragment unit 86 % busy.

`duodeck-sarek %command%` (or `profile set APPID components.dxvk sarek-1.14.1`) puts the whole prefix on Sarek, Direct3D 8
and 9 included; Direct3D 8 also needs `PROTON_DXVK_D3D8=1`. Sarek's `d3d9` was 15-23 % slower than WineD3D in the test
programs (x64 43.6 against 37.1 fps, 32-bit 54.0 against 41.6), so WineD3D stays the default, but a 32-bit game can be
far slower on WineD3D: Hotline Miami's original engine (`HotlineMiami_Original.exe`, Direct3D 8, 32-bit, at its first
prompt) runs at about 20 fps on WineD3D and 59.1 fps (60 Hz cap) on Sarek. Wine's 32-bit OpenGL layer
(`wow64_map_buffer`) used to copy each mapped 512 KB vertex buffer in and out, 6934 times per frame, which held WineD3D
to 0.8 fps until `wine/0003`. What is left is CPU time in the game's and WineD3D's x86 code under FEX. Run a 32-bit
Direct3D 8 or 9 game that is slow this way on Sarek.

Limits: the test programs use no geometry shaders, stream output or tessellation, which PanVK lacks on this GPU
([compatibility-parity.md](compatibility-parity.md)). A game that needs them fails or draws wrongly under Sarek too.

Under Valve's Proton, WineD3D tells games the GPU is an "NVIDIA GeForce 6800" (vendor 0x10de); GE-Proton reports
"Mali-G52 r1 MC1 (Panfrost)" (vendor 0x13b5). Mesa reports ARM's vendor ID with no device ID, which is not in Wine's GPU
list, so Valve's WineD3D falls back to the NVIDIA card for the feature level (9_3). Only the name and IDs differ: video
memory, shader model, workarounds, rendered frame and frame rate (46.5-46.9 fps) are the same. A game that picks settings
from the vendor ID sees an old NVIDIA card under Valve's Proton.

## Linux games (x86)

Steam runs them under its FEX tool. The tool needs an x86 system, which DuoDeck builds from Arch Linux packages
(`tools/build-fex-rootfs.sh`) and ships as a 171 MB compressed image. Its Mesa (`packages/fex-mesa`) has Panfrost as its
only driver, so an x86 game draws on the GPU or fails at start; Arch's x86 Mesa would fall back to the CPU.

- A game that asks for a Steam Linux Runtime (VVVVVV asks for 3.0, Hotline Miami for 1.0) goes through FEX and then that
  runtime's container. Forcing a runtime under Compatibility does the same.
- A game that asks for none gets Steam's "native" setting: Steam starts its x86 program directly, with no FEX in the
  command (Into the Breach). Without help that cannot run on an arm64 system.

DuoDeck registers a kernel handler for x86 and x86-64 programs (`/usr/lib/binfmt.d/duodeck-fex.conf`), so the "native"
setting works with no setting per game. The handler, `/usr/lib/duodeck/fex-binfmt`, runs the program under Steam's FEX
with the same x86 system. Old games built for Steam's first runtime (scout) need libraries this system lacks, such as
32-bit SDL2, fontconfig and OpenAL; when Steam Linux Runtime 1.0 is installed, the handler offers scout's libraries the
system does not have, linked in `~/.local/share/duodeck-fex/legacy`.

Limits of the handler:

- It runs x86 programs for the `steam` user only. For root and other users an x86 program still fails, now with a
  message. arm64 programs are not affected.
- Without Steam's FEX tool (app 3127680) or the x86 system it stops at once with a message.
- Games that ask for a runtime keep Steam's own chain: FEX starts the programs inside it itself.
- Forcing Steam Linux Runtime 1.0 under Compatibility is still an option for a game that fails this way.

The handler also turns on FEX's OpenGL pass-through: the game's OpenGL calls go to the handheld's own Mesa, which runs
natively, instead of the game's x86 Mesa, which runs as translated code. With the driver native, Mesa's GL worker thread
(`mesa_glthread`, needs a patch in DuoDeck's Mesa, `packages/mesa`) can take the driver's work off the game's thread, so
the handler turns that on too. `DUODECK_FEX_GL=0 %command%` turns both off, `DUODECK_FEX_GLTHREAD=0 %command%` only the
worker thread. The files are in `/usr/lib/duodeck/fex/`:

- `ThunksDB.json`: Steam's FEX tool names the x86 GL library only in `/usr/lib`, where the x86 system keeps the 64-bit
  one; 32-bit games load it from `/usr/lib32` and never matched. This one names both.
- `HostThunks/libGL-host.so` (`rootfs/src/fex-gl-host.c`) sits in front of the FEX tool's host library. A game that first
  asks for a GL version the GPU lacks (Half-Life asks for 4.2, Panfrost has 3.1) gets `GLXBadFBConfig` on the host's X
  connection, which the game's own error handler never sees, so Xlib ended the game. The wrapper catches that error and
  returns no context, and the game asks for a lower version.

32-bit games also read their gamepad through a library FEX preloads into every x86 program (`FEX_ENV`, set by the
handler and by `fex_tool_defaults` below; `rootfs/src/fex-evdev32.c`, one build per x86 architecture in
`/usr/lib/duodeck/fex/preload/`). To the kernel FEX is a 64-bit process, so input devices hand it 24-byte events; a
32-bit program expects 16-byte ones and read garbage: SDL saw the pad, but no button arrived (FEX issue 4114).
FEX asks the kernel for the 32-bit layout with `PR_SET_COMPAT_INPUT`, which only kernels with that out-of-tree patch
have; DuoDeck's does not. The library converts events read from and written to input devices, and the force-feedback
upload, and does nothing on a kernel with the patch. A launch option that sets `FEX_ENV` replaces it.

| Game (FEX's x86 memory ordering off) | Without | Pass-through | Pass-through and worker thread |
|---|---|---|---|
| Half-Life, opening tram ride | 29.8 fps | 33.9 fps | 38.4 fps; main thread 12-15 ms per frame instead of 24-35 |
| Half-Life: Blue Shift, main menu | 43.9 fps | 49.2 fps | not measured |
| Into the Breach (64-bit), main menu | 58.7 fps, game 50 % of a core | 58.6 fps, 37 % | not measured (60 Hz cap) |

### Hotline Miami

The Linux version reaches its main menu under FEX, but its controller does not work, so use the Windows version with
Proton. At the main menu:

| | Proton 11.0 ARM64 | Linux version under FEX |
|---|---|---|
| Frame rate | 60 fps | 39-41 fps |
| Controller | works | no |
| CPU, all four cores | 81 % | 49-51 % |
| Memory of Steam and the game | 1637 MB | 1420-1469 MB |
| Play to launcher window | 86-90 s (about 7 min the first time) | 46-56 s |

The controller fails because the game opens the first joystick device, `/dev/input/js0`. On DuoDeck that is the
handheld's own stick, which is hidden from games; Steam's controller is `js2`. Other games that open `js0` directly would
be affected the same way. The Linux version's launcher ignores the buttons: tap **Start** on the top screen.

Under Proton, a launcher window like this one is driven by Proton's gamepad helper, xalia. xalia asks Direct3D (DXGI) for
the screen, and Valve's DXVK has none on this GPU ([panvk-dxvk.md](panvk-dxvk.md)): xalia exits with "No displays
available". With WineD3D, or with DuoDeck's Proton and its Sarek `dxgi`, xalia stays running, the D-pad moves its cursor
between the launcher's options and A on **Start** starts the game.

On Proton the main menu holds the screen's 60 Hz. In the first tutorial room the game runs at 24.4-26.9 fps with the
engine's main thread using a whole core (93 %) and the GPU 25-27 % busy, so the engine is the limit. The game is OpenGL
(PhyreEngine), so WineD3D settings do not apply. FEX's OpenGL pass-through, which every Linux game in a runtime
container gets by default ([Half-Life](#half-life-goldsrc)), gained 1-3 fps in the Linux version's menu.

## FEX's code cache

Proton for ARM64 (Valve's and DuoDeck's) runs a game's x86 code through FEX and keeps what FEX translates between
starts: Proton turns FEX's disk cache on, and FEX stores it in `steamapps/shadercache/<appid>/fex-emu/DiskCache/`. One
file per game, FEX version and FEX setting combination, at most 1 GiB each; folders from older FEX versions are removed
when a game starts. Balatro's is 102 MB after many runs.

A warm cache cuts FEX's translation time to Balatro's first frame from 3.4-4.6 s to 0.6-0.9 s. The time to the first
frame does not change, because most of it passes before the game's process starts (Steam, the container, Wine), and the
menu frame rate (35-36 fps) does not change either.

Steam's FEX tool, which runs Linux games, has turned the same disk cache on since Valve's update of 2026-12-05, with
the same folders. FEX's experimental code cache (`FEX_ENABLECODECACHINGWIP=1`) is a different feature; it made no
measurable difference to the start and DuoDeck leaves it off. FEX's x86 memory
ordering (`FEX_TSOENABLED=0` turns it off) keeps multithreaded x86 code correct; without it a game can crash or
misbehave, so DuoDeck leaves it on and it stays a per-game choice. It saved Balatro 4-6 % CPU in the menu with no gain in
frame rate.

## DuoDeck's FEX build

x86 Linux games run on DuoDeck's build of the FEX version in Steam's FEX tool (`packages/duodeck-fex-emu`). Three
speed changes: an indirect x86 jump or call branches straight to the code of the target it saw first instead of looking
it up each time; translated blocks no longer store their header on entry (signal handling finds it from the code
address); and a 32-bit call to a `get_pc_thunk` (how 32-bit libraries read their own address) becomes a plain move.
Portal on the RG DS (Balanced), where the portals are open: 11.7 -> 12.5 fps from the first, nothing measurable from the
second; on Performance the third takes the view through a portal from 13.4 to 13.9 fps.

Since the tool turned the disk cache on, two fixes keep Linux games starting. Blocks loaded from the cache are indexed
like new ones; before 2612-4 a game with a warm cache crashed at start. A process that forks no longer hangs when FEX's
cache writer holds a lock at that moment: Steam's runtime container forks at every start, and Half-Life, Blue Shift,
Portal and VVVVVV hung before their first window. Upstream FEX 2612 has the same code.

`duodeck-steam` swaps in the binary at each session start while the tool holds Valve's build of the same FEX commit or
an older DuoDeck build of it; a Steam update of the tool brings Valve's binary back until the package follows.
`DUODECK_FEX=valve` in `session.conf` keeps Valve's binary. For one game, `FEX_INDIRECTBRANCHCACHE=0 %command%` turns
the first change off and `FEX_BLOCKENTRYHEADERSTORE=1 %command%` the second.
Proton games are not affected (Proton has its own FEX).

## Java games (Mindustry)

A Java game packaged with packr (a small launcher, its `.json` and a bundled Java) ships Java for x86-64 only. Mindustry's
own x86 Java under FEX crashes while loading (5 of 5) whatever JVM or FEX flags were tried. DuoDeck can run the game's own
jar with Arch's arm64 Java instead. This is opt-in per game: set its launch options to

```
duodeck-java %command%
```

`duodeck-java` reads the class path, main class and Java options from the launcher's `.json` and runs them with the
system's Java of the same major version (Java 25 for Mindustry 160.8). The game's files are not changed.

Some of the game's native parts exist only for x86-64. The `duodeck-java-natives` package
(`packages/duodeck-java-natives`) builds arm64 replacements into one jar that goes first on the class path:

- Arc's SDL library (`libsdl-arcarm64.so`), built from Arc's sources at the version Mindustry 160.8 uses. Without it the
  game cannot open a window.
- A stand-in for the Steam library's entry class. Valve ships no arm64 `libsteam_api.so`, so the real one fails; Mindustry
  then shows a Steam error at every start, writes a `steam-error-log-*.txt` and leaves copies of the x86 libraries in
  `/tmp`, the home folder and its own folder. With the stand-in it sees Steam as not running and starts quietly.

With Steam Linux Runtime 1.0 installed, Steam would start Mindustry inside that runtime through FEX. `duodeck-java` drops
those steps and runs Java directly under Steam's reaper; playtime and the controller configuration still apply.

Mindustry opens a 900x700 window and lays out its interface for that, but gamescope's X screen is 640x480: the bottom row
fell outside the screen, and at 640x480 with the interface at 100 % the logo covers Play. `duodeck-java` passes the screen
size (`-width 640 -height 480`) and, once, sets the interface scale (Settings > Graphics > UI Scale) from 100 % to 70 %. A
scale set back to 100 % afterwards stays.

Start time. The first start records which classes the game loads. Java writes the record when the game quits from its own
Quit button; Steam's Exit Game ends Java before it writes, so the next start records again. From
the record Java builds an AOT cache in `~/.cache/duodeck-java` (67 MB, about 45 s at low priority, outside Steam). A new
record is made when the game or Java changes; `DUODECK_JAVA_AOT=0 duodeck-java %command%` turns this off. The game's
"Total time to load" was 62.0-62.8 s without the cache and 34.5-38.6 s with it, about 40 % less.

From Play to the menu's first frame with the AOT cache: about 9 s with warm file caches, 12.5-15.6 s with cold ones and
18-25 s as the first start after a reboot.

Through Steam, Mindustry runs the main menu at 58.0-60.0 fps and Ground Zero at 55.2-59.3 fps (slowest 5 % 20-23 ms, GPU
43-45 % busy, CPU 53-63 %); the game's main thread uses 77-83 % of a core. The gamepad works through Steam's template for
the game: D-pad and left stick move, the right stick moves the pointer, the right trigger clicks.

What you give up: everything that needs the Steam library: achievements, the Workshop, Steam multiplayer and friends.
Saves stay in the game's `saves` folder and Steam Cloud still syncs them, as Steam does that itself.

## LÖVE games (Balatro)

A LÖVE game for Windows is one `.exe` with the game data appended. DuoDeck can run that data with Arch's own arm64 LÖVE
instead of Proton. This is opt-in per game: set its launch options to

```
duodeck-love %command%
```

Keep a compatibility tool selected so that Steam downloads the Windows files. Nothing is copied or changed in the game's
folder.

Balatro 1.0.1o at its main menu, same graphics settings:

| | Proton 11.0 ARM64 | `duodeck-love` |
|---|---|---|
| Frame rate | 35 fps | 36 fps |
| Play to main menu | 70-100 s | 40-50 s |
| CPU, all four cores | 44 % | 24 % |
| Memory of Steam and the game | 1631 MB | 1315 MB |
| Temperature | 70 °C | 65 °C |

In a run with a hand on screen the game's main thread is the limit (95-96 % of a core), not the GPU. The frame rate
depends on Balatro's own graphics settings more than on how it runs: bloom 2 and CRT 100 gives about 36 fps, a new
install's defaults (bloom 1, CRT 70) 60 fps with the native version.

What you give up: Steam achievements, and Steam Cloud. Saves start empty in `~/.local/share/love/Balatro`, separate from
the Proton and Cloud save. The sticks, the triggers and touch have not been tested.

### Balatro's frame rate: render at a lower resolution

With bloom 2 and CRT 100 Balatro's menu is limited by the GPU's fragment work (93 % busy at 800 MHz), so the frame rate
follows the number of pixels drawn. A per-game resolution override makes the game draw at a smaller size; gamescope
scales the result to the screen with a display plane, without GPU work. Main menu, Proton 11.0 ARM64:

| Game resolution | Frame rate | Slowest 5 % |
|---|---|---|
| Default (640x480) | 34.6-35.6 fps | 29.6-30.8 ms |
| 576x432 | 39.9-40.0 fps | 28.8-28.9 ms |
| 640x360 | 39.8 fps | 30.7 ms |
| 512x384 | 46.2-46.5 fps | 28.7-29.1 ms |
| 480x360 | 58.7-59.6 fps | 18.6-19.6 ms |

480x360 reaches the screen's 60 Hz; the picture is softer. Steam's own menu (Properties > General > Maximum Game
Resolution) offers only preset sizes, none of them 4:3 and smaller than 640x480; the closest is 640x360, a 16:9 picture.

`duodeck-res` sets a size from a launch option: `duodeck-res 480x360 %command%`. It sets the size of the game's X server
through gamescope before the game starts and puts the old size back when the game exits. Balatro stores the size it ran
at in its `settings.jkr` and writes it again at every start, so going back to the default restores 640x480.

Lowering bloom and CRT in Balatro's own settings is the other lever.

## Games tried

Games from the library that had never been played, installed and started. "Slowest 5 %" is the 95th percentile frame time.

| Game | How it runs | Result | Best setting |
|---|---|---|---|
| VVVVVV | Linux x86-64, FEX (Steam Linux Runtime 3.0) | Gamepad works. 60.1 fps in the menu and first room; GPU 18 % at 200 MHz | As installed |
| Into the Breach | Linux x86-64 (OpenGL), FEX through DuoDeck's x86 handler | Menu 59.1-59.3 fps (draws at 1280x720, its smallest size); GPU 37 % | As installed |
| TIS-100 | Windows (Unity, Direct3D 11), Proton 11.0 ARM64 | Play needs the on-screen keyboard (Steam + X). 3.6-4.1 fps with WineD3D (its command thread at 72-83 % of a core), 54.0-58.3 fps with Sarek, the default for Direct3D 11 | As installed |
| Titan Souls | Windows only (OpenGL), Proton 11.0 ARM64 | Gamepad works. 44.3-45.7 fps at the title, 36.4 fps in the first area; main thread 86 % of a core, mostly x86 code under FEX | `FEX_TSOENABLED=0 %command%`: 48.3-48.4 fps at the title |
| Half-Life | Linux 32-bit (GoldSrc), FEX | Touch moves the main menu. [Half-Life](#half-life-goldsrc) | The shipped profile, no launch options |
| Half-Life: Blue Shift | Linux 32-bit (GoldSrc), FEX | Plays. Opening tram ride 44.8 fps (35.2 shown), walking 43.7 fps. Steam's default layout gives it only a gamepad, which the menu and the sticks ignore. [Gamepad in GoldSrc](#gamepad-in-goldsrc) | Controller layout "Keyboard (WASD) and Mouse" |
| Portal | Linux 32-bit (Source 2007), FEX | About 27 fps in the first cell and 13-20 fps in later chambers at its own settings. [Portal](#portal-source) | The shipped profile; lower settings are an opt-in |
| Mindustry | Linux (Java 25) on arm64 Java | Gamepad works. 55.2-59.3 fps in Ground Zero | `duodeck-java %command%` |

- Half-Life: Blue Shift under Proton 11.0 ARM64 stops with "Failed to create SDL Window, unsupported video mode".
- Some games show a Steam notice first (On-Screen Keyboard, Magnifier Tool) that waits for A.

## Half-Life (GoldSrc)

Half-Life (app 70), 640x480, from the main menu through New game to the opening tram ride. The ride takes no input and runs
the same way every time, so it makes a fixed spot.

Steam starts Half-Life through its FEX tool and the Steam Linux Runtime container (soldier, with scout's libraries), not
through DuoDeck's x86 handler. At each Steam start `duodeck-steam` therefore gives the tool the handler's defaults
(`fex_tool_defaults`), for every x86 Linux game it runs, with no launch option:

- `ThunksDB_GL:1` turns on FEX's GL pass-through.
- `Multiblock:1` keeps FEX's multiblock on; the FEX tool turns it off when `STEAM_COMPAT_FEX_CONFIG` does not name it,
  which cost 4-8 fps here. `TSOEnabled:1` keeps the memory ordering on, as the tool does by default.
- `FEX_THUNKHOSTLIBS` names DuoDeck's wrapper of the host GL library, which the game needs to start (the `GLXBadFBConfig`
  fault above). The container's `/usr` is the handheld's own, so the path is the same inside.
- `mesa_glthread=true` starts Mesa's GL worker thread.
- `FEX_ENV` preloads the input event conversion for 32-bit programs (see the handler above).

A launch option still wins over these defaults. Memory ordering off is not one of them, because it is a correctness
trade: it costs about 45 % of the frame rate here, and nine runs without it showed no fault. A game's profile turns it
off (Half-Life's and Portal's do); for any other game it is a launch option.

```
FEX_TSOENABLED=0 %command%
```

With the defaults alone (memory ordering on, no launch option, no profile) the tram ride runs at 52.8-59.4 fps, against
14.2-32.6 fps with Steam's tool as shipped. Without the defaults the game draws through its own 32-bit x86 Mesa under
FEX, so the GPU driver runs as translated code and the GPU (32-43 % busy) is not the limit.

The profile ([Game profiles](profiles.md), `profiles/70.json`) only turns the memory ordering off; its Steam tool is
`duodeck-linux-scout`, which runs the same FEX and container chain as Steam's own, and Steam's FEX tool applies it when
Valve's runtime tool is picked instead. The pass-through, the host library wrapper, multiblock and the worker thread
are the defaults above. A profile can turn any of them off with `false`.

### Gamepad in GoldSrc

GoldSrc's menus read only keyboard and mouse. In game the pad's buttons arrive through SDL (with the event conversion
above), but the sticks move nothing in Blue Shift: the engine sets `joyforwardsensitivity`, `joysidesensitivity`,
`joypitchsensitivity` and `joyyawsensitivity` to 0 for a game client that does not declare `joysupported`, and Blue
Shift's client (2026-11-27 build) does not; Half-Life's (2026-12-01) does. Setting the cvars has no effect.

What makes the pad work is Steam Input's keyboard and mouse output, as on a Deck:

- Half-Life ships a Steam Input manifest whose layouts send keys and the mouse.
- Blue Shift has none, and Steam's default layout for it sends only a virtual gamepad (Valve rates it Playable on the
  Deck: "default controller configuration not fully functional"). In the game's controller settings, pick the template
  "Keyboard (WASD) and Mouse": left stick WASD, right stick mouse, R2 and L2 the mouse buttons, Start Escape, A Space,
  B E (use), d-pad the arrow keys. A community layout works the same way.

The main menu also answers touch.

## Portal (Source)

Portal (app 400), 640x480. Steam installs only the Windows files (`hl2.exe`) and sets Proton 11.0 ARM64 at the first
install. Setting the compatibility tool to the Steam Linux Runtime makes Steam add the Linux files (38 MB, `hl2_linux`,
32-bit), and the game then runs under FEX like Half-Life. Changing the tool alone leaves the old files ("Update
delayed"); the next start fetches the other depots. Before the game starts, Steam shows Steam Input notices and
"Processing Vulkan shaders", which wait for A (Skip); the game's own window follows 70-85 s later and the first picture of
a map 95-105 s after that, because the game compiles its shaders at load as translated x86 code.

Test spot: the opening cell of `testchmb_a_00` (`+map testchmb_a_00`). Once the portals open, the frame time is about twice as
long (median 35 ms before, 74 ms after), so each row has two numbers: cell closed / portals open.

Until 2026-12-10 some launches had no sound (fixed in [packages/wireplumber](../packages/wireplumber)), and a silent Portal
runs faster: the main thread saves 2-12 ms per frame. Figures marked † come from silent launches, so only the difference
between them counts. For the settings tables before Mesa's `0012` it is not known.

At the game's own settings (the first table), then with the lower settings of the opt-in below (the second):

| Setting | fps, cell closed / portals open |
|---|---|
| Linux program under FEX, no options, the game's automatic (highest) settings | 14.5 / 4.7, 4.6 |
| `FEX_TSOENABLED=0` | 17.1 / 5.5, 5.8 |
| shipped: `FEX_TSOENABLED=0`, pass-through, `Multiblock:1` and the worker thread | 16.4 / 6.2, 6.2 |
| the same with Mesa 26.3.1-3.9, but memory ordering on | 26.6 / 11.8 (three runs) |
| the same with memory ordering off | 27.5 / 13.4 (one run) |

Mesa's `0012` ([packages/mesa](../packages/mesa/README.md)) stops sRGB switches from splitting Panfrost's MSAA batches;
the rows above the last two were measured before it. Until the profile also reached Valve's runtime tool, the game ran
with memory ordering on (the second-to-last row). Turning it off takes the main thread from 32 to 27 ms per frame with
the cell closed and from 73 to 61 ms with portals open; with the cell closed the fragment unit (31 ms) is now the limit.
Turning on the spot in the cell at the game's own settings: 19.8 / 7.1 fps before `0012`, 28.4 / 12.4 after (all †).

| Lower settings (opt-in), with | fps, cell closed / portals open |
|---|---|
| `FEX_TSOENABLED=0` | 27.7 / 7.3, 7.3 |
| plus FEX's OpenGL pass-through | 33.9 / 9.2, 9.0 |
| plus Mesa's GL worker thread | 38.8 / 11.4, 10.9 |
| the shipped FEX settings | 40.5 / 11.1, 11.2 |

Runs of one recipe differ by about 2 fps. The lower settings gave about 40 and 11 before Mesa's `0012`.

Shipped build (Mesa 26.3.1-3.10) across the game, at its own settings: six maps in one launch, each loaded with `map`,
the player put at a fixed spot and angle (`setpos`/`setang`, with `god` and `notarget`) and measured standing still
for 15 s; two launches with sound.

| Map | View | fps, mean (range) | Main thread / fragment unit, ms per frame |
|---|---|---|---|
| `testchmb_a_00` | inside the first cell | 27.3 (27.3-27.3) | 31 / 29 |
| `testchmb_a_01` | through an open portal | 17.5 (15.8-19.3) | 40 / 35 |
| `testchmb_a_07` | over the chamber | 15.9 (15.7-16.1) | 55 / 44 |
| `testchmb_a_11` | chamber with turrets | 19.6 (19.4-19.8) | 44 / 36 |
| `testchmb_a_14` | the large chamber | 13.3 (13.1-13.5) | 61 / 40 |
| `escape_02` | GLaDOS's chamber | 13.4 (13.2-13.5) | 69 / 36 |

The main thread (translated x86 code) is the limit on every map. Mesa's `0013` took the fragment unit's time down by
1.6-3.6 ms per frame; before it, the first cell was held back by the GPU (32 ms) at the same fps.

Memory ordering off is worth 7-42 % per map (median 15 %) over on. Two passes of all 18 story maps with each
setting showed no crash, hang, new console error or picture difference. Standing still barely exercises the physics
and AI threads, and the public Source SDK code has two hand-offs that rely on x86 ordering, both when a map or model
first loads, so a rare crash there is possible; a crash report with ordering off is the first thing to check.

Portal uses the Steam Linux Runtime (`steamlinuxruntime`) or `duodeck-linux-scout`; the shipped profile
([Game profiles](profiles.md)) applies with either. It sets the FEX and Mesa settings only; the game keeps its own
resolution and graphics settings (the automatic setup chose 4x MSAA, 16x anisotropic filtering, full HDR, motion blur,
shadow depth textures and vertical sync).

At the lower settings the game is CPU-bound: in the portal view the render thread is 87-91 % busy at the top CPU clock
and the fragment unit 33-38 %. At the game's own settings the fragment unit is the limit: 80-91 % busy with the shipped
settings, 62-81 % with no options, which is why the FEX settings add about 12 % cell closed and 30 % where portals are
open there, against 55-60 % at the lower settings. At the lower settings the pass-through (+10-16 %) and the worker
thread (+14 % cell closed, +20-25 % portal view) are the measured gains.

In the portal view at the lower settings the main and material threads each need 55-64 ms of translated x86 code per
frame, spread over hundreds of functions, and the cores mostly wait on memory (0.12-0.22 instructions per cycle). A fixed
L1 lookup cache, FEX's L2 lookup cache, huge pages and Steam's FEX-2612 gained nothing beyond run-to-run noise (up to
8 %), so DuoDeck ships none of them; [DuoDeck's FEX build](#duodecks-fex-build) is what helped.

In the game the first Start press after the map loads does nothing and the next opens the game menu; the D-pad and A work
in it and in the main menu. Touch starts a new game. Save and Load work (a save is `half-life-NNN.sav`; the console prints
`KeyValues::SaveToFile: couldn't open file "save/half-life-011.sav.kv"`, which does not stop the load). Audio plays.

### Lower settings (opt-in)

The lower settings in the table above are not shipped: they trade picture quality for frame rate, which is your choice.
What helped, in order: `mat_antialias 0`, `mat_hdr_level 0`, `mat_forceaniso 1`, `mat_picmip 2`, `r_rootlod 2`, shadows
and flashlight depth textures off, `mat_specular 0`, `mat_vsync 0`, `r_decals 0`, `r_drawdetailprops 0`,
`cl_detaildist 0`. `r_portal_stencil_depth 1` keeps the portal view correct; `0` is faster there (21 fps) but draws noise.

With the shipped profile, put your own settings in your override, `~/.local/share/duodeck/profiles/400.json`:

```json
{
  "args": {"exe": "hl2.sh", "add": ["-novid", "+exec", "duodeck.cfg", "+mat_antialias", "0", "+mat_forceaniso", "1",
                                    "+mat_hdr_level", "0", "+mat_picmip", "2", "+r_rootlod", "2",
                                    "+mat_reducefillrate", "1", "+mat_specular", "0"]},
  "files": [{"path": "portal/cfg/duodeck.cfg", "source": "400/duodeck.cfg"}]
}
```

and the file it places, `~/.local/share/duodeck/profiles/files/400/duodeck.cfg`:

```
// Lower rendering for the RG DS: run with +exec duodeck.cfg.
mat_motion_blur_enabled 0
mat_vsync 0
mat_specular 0
r_shadowrendertotexture 0
r_flashlightdepthtexture 0
r_shadows 0
r_3dsky 0
r_waterforceexpensive 0
r_portal_stencil_depth 1
r_portal_use_complex_frustums 0
r_drawdetailprops 0
r_decals 0
cl_detaildist 0
echo DUODECK_CFG_APPLIED
```

then `duodeck-components profile apply 400`. `profile reset 400` takes it away again. Without the profile, the same
arguments work as launch options after the variables of [Half-Life](#half-life-goldsrc) and `%command%`, with the file
copied to `Portal/portal/cfg/duodeck.cfg` by hand.

The game archives these cvars: at exit it writes them into `cfg/config.cfg`, which Steam Cloud syncs to your account, so
they stay (here and on other devices) after you remove the override. To put them back, set the options in the game's
video settings.

A Source game's command line is limited to 512 characters, so the other cvars are in the file, which the engine runs
(`echo DUODECK_CFG_APPLIED` shows in the console log). Cvars that change how materials load (`mat_antialias`,
`mat_hdr_level`, `mat_picmip`, `mat_forceaniso`, `mat_reducefillrate`, `mat_specular`) must stay on the command line.
The file is not part of Steam Cloud and the game does not write it.

## GPU clock, memory clock and composition

Balatro's menu (35.5 fps, Proton 11.0 ARM64) is limited by the GPU core, not by clocking, memory or composition.

- **GPU governor.** `simple_ondemand` (the default, 200-800 MHz) sits at 800 MHz for 100 % of samples while a game runs, so
  `performance` changes nothing (35.4-35.6 against 35.4-35.7 fps). The kernel has no `upthreshold` or `downdifferential`
  files, so there is nothing to tune and DuoDeck ships no governor setting.
- **GPU-bound at the top clock.** The fragment queue is busy 97.3 % of the time, and capping the clock gives 13.3 fps at
  300 MHz, 17.7 at 400, 30.9 at 600, 33.3 at 700 and 35.5 at 800. More frames need less work per frame (Balatro's bloom and
  CRT settings).
- **DDR.** The memory is LPDDR3 at 920 MHz (`clk_scmi_ddr`). The boot loader's DDR blob (Rockchip's
  `rk3568_ddr_1056MHz_v1.23.bin`) trains four rates: 324, 528, 780 and 920 MHz. Firmware can switch between them at runtime
  in under a millisecond through Rockchip's SIP DRAM calls, but it refuses any other rate, so nothing in the kernel can
  raise the clock. The blob's nominal 1056 MHz stops at 920 for LPDDR3, just below LPDDR3's 933 MHz limit. No Rockchip
  blob trains LPDDR3 higher, so a faster clock would need a patched loader running the memory out of spec. Balatro's menu
  moves about 1.1 GiB/s, about 16 % of the peak, and stays at 30.8-30.9 fps at 780 and 920 MHz (GPU capped at 600 MHz by
  the Balanced profile). Portal is memory-latency bound. At 1608 MHz CPU, going from 780 to 920 MHz raises the open view
  from 38.1 to 42.4 fps and the portal view from 11.7 to 12.9 fps (launches without sound, see [Portal](#portal-source)),
  about 11 % for 18 % more clock. Cache misses per
  instruction stay the same, and three runs per rate do not overlap.
- **Heat.** Over 8 minutes at the menu the temperatures rose from 65 to 69.4 °C and the frame rate slid from 35.35 to
  35.06 fps. Both zones start throttling at 70 °C; longer sessions were not measured.
- **Composition.** At the menu the main screen scans out Balatro's buffer directly (`Smart1`, linear, plus mangoapp's
  layer on `Esmart0`); gamescope does no GPU work. The bottom-screen companion uses about 1.6 % of GPU time.

## Steam's screensaver

Steam shows its screensaver over a running game after five minutes without input. Touch input resets that timer. Turn it
off under Settings > Customization, "Show screensavers when playing a game". DuoDeck leaves it on.

## Performance overlay

Quick Access > Performance shows MangoHud's overlay (levels 1 to 4, sized for 640x480). Showing it costs frame rate in
games limited by the GPU: Balatro's menu ran at 33.6 to 33.8 fps with the overlay off and 28.3 fps at level 1. With the
level set to Off there is no cost. Read frame rates with the overlay on as a lower bound.
