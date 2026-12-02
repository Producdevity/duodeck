# Running games

What was tried on the RG DS with a signed-in Steam. Anything not listed here is untested. Frame rates are at 640x480
output unless noted.

## Windows games

Force **Proton 11.0 (ARM64)** in the game's properties under Compatibility. The games here were run that way. Valve's
default, x86-64 Proton under FEX, is untested with DuoDeck's x86 system.

Before every start of a Windows game with install scripts (most have the Visual C++ redistributable), Steam runs
`iscriptevaluator.exe` through Proton. It starts Wine, finds every step already done and exits, and Steam keeps no
record of that. DuoDeck skips the run when the prefix's registry shows every step as done: `duodeck-steam` copies
`/usr/lib/duodeck/proton/user_settings.py` into each Proton folder and Proton loads it at start-up. A `user_settings.py`
of your own is left alone. A new or changed step, or a kind of step the check does not know, still runs the evaluator.
`PROTON_SKIP_DONE_INSTALLSCRIPTS=0` in `session.conf` turns the skip off. Balatro, `RunGame` to first frame: 49.5, 60.0
and 53.3 s without the skip, 40.6, 36.8 and 35.3 s with it.

Where the rest of the start goes (Balatro with warm file caches, 29 s; with cold caches the start took 46.7 s): about 13 s in
Steam's launch tasks and two pressure-vessel containers, 8 s in Proton and Wine's services, 8 s from the game's process
to its first frame. Steam's web interface (`steamwebhelper`) uses 5-7 core-seconds in almost every step and competes
with the rest for the 4 cores. Runs differ by 5-10 s, so only alternating pairs say anything.

- **Xalia** lets a gamepad drive the windows of Windows launchers (Hotline Miami's, for example), so it stays on. A game
  without a launcher window starts about 3 s sooner with `PROTON_USE_XALIA=0 %command%` (8 pairs, faster in 7).
- Tried without a worthwhile gain: Steam's web interface at idle CPU priority during the start (0.4 s);
  `PRESSURE_VESSEL_VARIABLE_DIR` on tmpfs (1.8 s instead of 2.9 s per container start, but 300-420 MB of RAM per start);
  `PRESSURE_VESSEL_GC_RUNTIMES=0` (2.3 s instead of 2.9 s, but a 400 MB runtime tree stays on the card per start);
  `PRESSURE_VESSEL_GENERATE_LOCALES=0` (none).

## Direct3D 10 and 11 games (DXVK-Sarek)

WineD3D cannot run Direct3D 10 or 11 on this GPU: its OpenGL renderer needs GLSL 1.50 for shader model 4 and Panfrost
has 1.40, so it stops at feature level 9_3 and `CreateVertexShader` fails ([panvk-dxvk.md](panvk-dxvk.md)). DXVK-Sarek
1.14.1 runs them. By default a game gets Sarek when it loads Direct3D 10 or 11 and WineD3D when it loads Direct3D 8 or
9, with no launch option.

### Per Direct3D version: `DUODECK_D3D11`

`DUODECK_D3D11=sarek` is the default in `session.conf`. DuoDeck's `user_settings.py`, which Proton imports before it sets
the prefix up, starts Proton again from a copy of its folder built from symlinks in
`~/.local/share/Steam/duodeck-sarek/`. The copy's DXVK folder holds Sarek's `d3d11`, `d3d10core` and `dxgi`, and `d3d9`
is switched back to Wine's own, so Wine's `d3d10.dll` calls Sarek's `d3d10core`. The copy is rebuilt when Proton or
Sarek changes. Proton's folder and the game's folder are not changed.

- `DUODECK_D3D11=wined3d %command%` as launch options puts everything on WineD3D for that game;
  `DUODECK_D3D11=wined3d` in `session.conf` does it for every game.
- It only acts while `PROTON_USE_WINED3D=1` (the session's value), so `duodeck-sarek` and the `duodeck-components` tools
  keep their own choice.
- DXVK logging stays off (`DXVK_LOG_LEVEL=none`) unless set: DREDGE crashed in Sarek's `dxgi.dll` while creating its
  device with `DXVK_LOG_LEVEL=info`, `DXVK_LOG_PATH` and the HUD set.
- The first start after a change of Proton, Sarek or this setting updates the game's prefix, which takes longer.

The copy also raises two Wine time limits (each found as an exact byte sequence, skipped when a Proton build lacks it),
because both failed with 32-bit programs while another job read large files from the card:

- Wait for `explorer.exe` (`NtUserWaitForInputIdle`): 10 s to 60 s. Stock Proton needed 4.0-6.6 s in 4 of 5 starts and
  30.7 s in the fifth, which then had no display driver and could not create a Direct3D device. For this change the copy
  holds real copies of Wine's loader files and `WINESERVER` points at the changed wineserver.
- Time wineserver gives a program's unix process to exit before `SIGKILL`: 0.5 s to 4 s. With 0.5 s Proton exited with
  247 in 7 of 12 runs although the game had quit normally; with 4 s the exit code was 0 in 9 of 9.

Sarek is shipped in `/usr/share/duodeck/dxvk-sarek`, built by `tools/build-d3dtests.sh`: ARM64EC with llvm-mingw, so
64-bit games run it natively, and i386 and x86-64 with mingw-w64 gcc. It includes `d3d10core` and `d3d8` and carries two
patches: no geometry shader in Sarek's own blit passes, and DXVK's `__cdecl` fix for `__wine_dbg_output` (DXVK
`9077e52`). The 32-bit llvm-mingw build hung at its first log line under FEX; the gcc build with the patch logs
normally.

Test programs from `tools/d3dtest` on the default path: D3D11 x64 42.5 fps and 32-bit 42.7 fps (127 DXVK log lines), D3D10
x64 39.8 fps, D3D9 32-bit 53.0 fps on WineD3D. DREDGE (Unity, Direct3D 11, 64-bit) with empty launch options reaches its
title menu within 5 minutes of the start, including the prefix update, at feature level 11.1, saves unchanged. BALLxPIT
(Unity, Direct3D 11) does the same: 12.8 fps in the menu, the fragment unit 86 % busy.

`duodeck-sarek %command%` still puts the whole prefix on Sarek, Direct3D 9 included. Sarek's `d3d9` was 15-23 % slower than
WineD3D in the test programs (x64 43.6 against 37.1 fps, 32-bit 54.0 against 41.6), so use it only for a Direct3D 9 game
that WineD3D runs badly.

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

| Game (FEX's x86 memory ordering off) | Without | Pass-through | Pass-through and worker thread |
|---|---|---|---|
| Half-Life, opening tram ride | 29.8 fps | 33.9 fps | 38.4 fps; main thread 12-15 ms per frame instead of 24-35 |
| Half-Life: Blue Shift, main menu | 43.9 fps | 49.2 fps | not measured |
| Into the Breach (64-bit), main menu | 58.7 fps, game 50 % of a core | 58.6 fps, 37 % | not measured (60 Hz cap) |

### Hotline Miami

The Linux version reaches its main menu under FEX, but its controller does not work, so use Proton 11.0 (ARM64). At the
main menu:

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
the screen, and with DXVK there is none, because DXVK rejects this GPU ([panvk-dxvk.md](panvk-dxvk.md)): xalia exits with
"No displays available". `session.conf` therefore sets `PROTON_USE_WINED3D=1`; with it xalia stays running, the D-pad
moves its cursor between the launcher's options and A on **Start** starts the game.

On Proton the main menu holds the screen's 60 Hz. In the first tutorial room the game runs at 24.4-26.9 fps with the
engine's main thread using a whole core (93 %) and the GPU 25-27 % busy, so the engine is the limit. The game is OpenGL
(PhyreEngine), so WineD3D settings do not apply. Pausing Xalia and FEX's x86 memory ordering off (`FEX_TSOENABLED=0`)
gave no gain. For a game in a runtime container like this one, `STEAM_COMPAT_FEX_CONFIG=ThunksDB_GL:1 %command%` turns
on FEX's OpenGL pass-through; it gained 1-3 fps in the menu, so it is not set for this game.

## FEX's code cache

Proton 11.0 (ARM64) runs a game's x86 code through FEX and keeps what FEX translates between starts: Proton turns FEX's
disk cache on, and FEX stores it in `steamapps/shadercache/<appid>/fex-emu/DiskCache/`. One file per game, FEX version and
FEX setting combination, at most 1 GiB each; folders from older FEX versions are removed when a game starts. Balatro's is
102 MB after many runs.

A warm cache cuts FEX's translation time to Balatro's first frame from 3.4-4.6 s to 0.6-0.9 s. The time to the first
frame does not change, because most of it passes before the game's process starts (Steam, the container, Wine), and the
menu frame rate (35-36 fps) does not change either.

Linux games run under Steam's FEX tool, an older FEX without this disk cache. Its experimental code cache
(`FEX_ENABLECODECACHINGWIP=1`) made no measurable difference to the start; DuoDeck leaves it off. FEX's x86 memory
ordering (`FEX_TSOENABLED=0` turns it off) keeps multithreaded x86 code correct; without it a game can crash or
misbehave, so DuoDeck leaves it on and it stays a per-game choice. It saved Balatro 4-6 % CPU in the menu with no gain in
frame rate.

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
Quit button (about 23 s that once); Steam's Exit Game ends Java before it writes, so the next start records again. From
the record Java builds an AOT cache in `~/.cache/duodeck-java` (67 MB, about 45 s at low priority, outside Steam). A new
record is made when the game or Java changes; `DUODECK_JAVA_AOT=0 duodeck-java %command%` turns this off. The game's
"Total time to load" was 62.0-62.8 s without the cache and 34.5-38.6 s with it, about 40 % less.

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

Lowering bloom and CRT in Balatro's own settings is the other lever. Panfrost's compressed-buffer packing
(`PAN_MESA_DEBUG=forcepack`) did not help.

## Games tried

Games from the library that had never been played, installed and started. "Slowest 5 %" is the 95th percentile frame time.

| Game | How it runs | Result | Best setting |
|---|---|---|---|
| VVVVVV | Linux x86-64, FEX (Steam Linux Runtime 3.0) | Gamepad works. 60.1 fps in the menu and first room; GPU 18 % at 200 MHz | As installed |
| Into the Breach | Linux x86-64 (OpenGL), FEX through DuoDeck's x86 handler | Menu 59.1-59.3 fps (draws at 1280x720, its smallest size); GPU 37 % | As installed |
| TIS-100 | Windows (Unity, Direct3D 11), Proton 11.0 ARM64 | Play needs the on-screen keyboard (Steam + X). 3.6-4.1 fps with WineD3D (its command thread at 72-83 % of a core), 54.0-58.3 fps with Sarek | `duodeck-sarek %command%` |
| Titan Souls | Windows only (OpenGL), Proton 11.0 ARM64 | Gamepad works. 44.3-45.7 fps at the title, 36.4 fps in the first area; main thread 86 % of a core, mostly x86 code under FEX | `FEX_TSOENABLED=0 %command%`: 48.3-48.4 fps at the title |
| Half-Life | Linux 32-bit (GoldSrc), FEX | Touch moves the main menu. [Half-Life](#half-life-goldsrc) | The shipped profile, no launch options |
| Half-Life: Blue Shift | Linux 32-bit (GoldSrc), FEX | The gamepad does not move the main menu, touch does. Menu 41.2 fps; 11.4 fps on the opening tram ride before pass-through | Pass-through, on by default: menu 49.2 against 43.9 fps |
| Portal | Linux 32-bit (Source 2007), FEX | About 16 fps in the first cell and 6 where portals are open at its own settings. [Portal](#portal-source) | The shipped profile; lower settings are an opt-in |
| Mindustry | Linux (Java 25) on arm64 Java | Gamepad works. 55.2-59.3 fps in Ground Zero | `duodeck-java %command%` |

- Half-Life: Blue Shift under Proton 11.0 ARM64 stops with "Failed to create SDL Window, unsupported video mode".
- Some games show a Steam notice first (On-Screen Keyboard, Magnifier Tool) that waits for A.

## Half-Life (GoldSrc)

Half-Life (app 70), 640x480, from the main menu through New game to the opening tram ride. The ride takes no input and runs
the same way every time, so three 20 s windows (15, 55 and 95 s after the first picture) make a fixed spot.

Steam starts Half-Life through its FEX tool and the Steam Linux Runtime container (soldier, with scout's libraries), not
through DuoDeck's x86 handler, so the handler's defaults ([Linux games](#linux-games-x86)) do not reach it. This launch
option sets the same things:

```
STEAM_COMPAT_FEX_CONFIG=ThunksDB_GL:1,Multiblock:1 FEX_THUNKHOSTLIBS=/usr/lib/duodeck/fex/HostThunks FEX_TSOENABLED=0 mesa_glthread=true %command%
```

- `ThunksDB_GL:1` turns on FEX's GL pass-through.
- `Multiblock:1` keeps FEX's multiblock on; the FEX tool turns it off when `STEAM_COMPAT_FEX_CONFIG` does not name it,
  which cost 4-8 fps here.
- `FEX_THUNKHOSTLIBS` names DuoDeck's wrapper of the host GL library, which the game needs to start (the `GLXBadFBConfig`
  fault above). The container's `/usr` is the handheld's own, so the path is the same inside.
- `FEX_TSOENABLED=0`: FEX's x86 memory ordering costs about 45 % of the frame rate here; nine runs without it ended with
  no crash or visible fault.
- `mesa_glthread=true` starts Mesa's GL worker thread.

| Launch option | fps in the three windows | Slowest 5 % | Game's main thread |
|---|---|---|---|
| none (Steam's "native" setting) | 13.7, 20.4, 21.5 and 19.8, 19.3, 20.1 | 74-128 ms | 85-90 % of a core |
| `FEX_TSOENABLED=0 %command%` | 23.3-27.8 | 50-87 ms | 32-37 ms per frame |
| the launch option above | 36.8, 39.5, 42.9 and 36.6, 41.7, 42.5 | 32-51 ms | 12-16 ms per frame |

With the launch option the worker thread (`hl_linux:gl0`) uses 41-47 % of a core and the main thread 52-58 %. Without it
the game draws through its own 32-bit x86 Mesa under FEX, so the GPU driver runs as translated code and the GPU (32-43 %
busy) is not the limit.

The same settings now ship as a profile ([Game profiles](profiles.md), `profiles/70.json`), so the game needs no launch
options. Its Steam tool is `duodeck-linux-scout`, which runs the same FEX and container chain as Steam's own and sets
the variables, plus a FEX app config with `Multiblock` and the pass-through, for the game. Checked on 2026-12-01 with
the tram ride, alternating A (profile, launch options only `%command% -game hlbench`) and B (the launch option above on
Steam's tool), the first window being the loading pause:

| Run | fps in the three windows | Slowest 5 % |
|---|---|---|
| A | 33.3, 40.6, 40.5 | 47, 34, 32 ms |
| B | 44.0, 36.2, 43.8 | 44, 45, 31 ms |
| B | 28.8, 38.2, 43.3 | 56, 38, 29 ms |
| A | 34.5, 45.6, 47.7 | 49, 33, 27 ms |

Both routes are inside the 36.6-42.9 fps above (A averages 40.4, B 39.1 over the six windows). With A the FEX processes
had `FEX_APP_CONFIG` (the file with `Multiblock` and the pass-through), `FEX_THUNKHOSTLIBS`, `FEX_TSOENABLED=0` and
`mesa_glthread=true`, and every file in `valve/SAVE` and the
`valve/*.cfg` files had the same checksums and times afterwards.

Not worth trying: the Windows version under Proton 11.0 ARM64 (14.3 fps in the first window; Steam's install script after
each switch of tool took 3 to 20+ minutes); `FEX_X87REDUCEDPRECISION=1` (no change); the game's software renderer `-soft`
(5.0 and 5.9 fps).

Save files. At the first change of map (about 40 s into a new game, and at every one after it) the game writes its
transition saves into `valve/SAVE`, a folder Steam Cloud syncs. If it cannot, the ride stops at that point. Steam Cloud
uploads the changed files when the game exits, so a test that starts a new game should not run in `valve`. A game folder
of its own does the same job and leaves `valve/SAVE` and the cloud alone:

```
Half-Life/hlbench/liblist.gam   game "Half-Life", startmap "c0a0", gamedll_linux "dlls/hl.so",
                                gamedll "dlls\hl.dll", fallback_dir "valve", type "singleplayer_only"
Half-Life/hlbench/dlls, cl_dlls copies of valve/dlls and valve/cl_dlls
```

and the launch option `-game hlbench` (after `%command%`). Its maps, models and sounds come from `valve`; its saves and
`config.cfg` are its own. Gamepad input in the game was not tested; the main menu answers touch.

## Portal (Source)

Portal (app 400), 640x480. Steam installs only the Windows files (`hl2.exe`) and sets Proton 11.0 ARM64 at the first
install. Setting the compatibility tool to the Steam Linux Runtime makes Steam add the Linux files (38 MB, `hl2_linux`,
32-bit), and the game then runs under FEX like Half-Life. Changing the tool alone leaves the old files ("Update
delayed"); the next start fetches the other depots. Before the game starts, Steam shows Steam Input notices and
"Processing Vulkan shaders", which wait for A (Skip); the game's own window follows 70-85 s later and the first picture of
a map 95-105 s after that, because the game compiles its shaders at load as translated x86 code.

Test spot: the opening cell of `testchmb_a_00` (`+map testchmb_a_00`). Once the portals open, the frame time is about 3.7
times higher (about 30 ms before, 110-150 ms after), so each row has two numbers: cell closed / portals open.

At the game's own settings (the first table), then with the lower settings of the opt-in below (the second):

| Setting | fps, cell closed / portals open |
|---|---|
| Linux program under FEX, no options, the game's automatic (highest) settings | 14.5 / 4.7, 4.6 |
| `FEX_TSOENABLED=0` | 17.1 / 5.5, 5.8 |
| **shipped: `FEX_TSOENABLED=0`, pass-through, `Multiblock:1` and the worker thread** | **16.4 / 6.2, 6.2** |

| Lower settings (opt-in), with | fps, cell closed / portals open |
|---|---|
| `FEX_TSOENABLED=0` | 27.7 / 7.3, 7.3 |
| plus FEX's OpenGL pass-through | 33.9 / 9.2, 9.0 |
| plus Mesa's GL worker thread | 38.8 / 11.4, 10.9 |
| the shipped FEX settings | 40.5 / 11.1, 11.2 |

Runs of one recipe differ by about 2 fps. At the game's own settings the shipped route runs at about 16 fps in the
cell and 6 where portals are open; the lower settings give about 40 and 11.

Portal uses the Steam Linux Runtime (`steamlinuxruntime`) or, with the shipped profile, `duodeck-linux-scout`
([Game profiles](profiles.md)). The shipped profile sets the FEX and Mesa settings only; the game keeps its own
resolution and graphics settings (the automatic setup chose 4x MSAA, 16x anisotropic filtering, full HDR, motion blur,
shadow depth textures and vertical sync).

At the lower settings the game is CPU-bound: in the portal view the render thread is 87-91 % busy at the top CPU clock and
the fragment unit 33-38 %. At the game's own settings the fragment unit is the limit: 80-91 % busy with the shipped
settings, 62-81 % with no options, which is why the FEX settings add about 12 % cell closed and 30 % where portals
are open there, against 55-60 % at the lower settings. A profile (lower settings) shows 63 % translated x86 code (the game and ToGL, the layer that turns Direct3D 9 into OpenGL), 20 %
Mesa's `libgallium`, 10 % kernel, 2 % `panfrost`. At the lower settings the pass-through (+10-16 %) and the worker thread (+14 % cell closed,
+20-25 % portal view) are the measured gains. Tried without gain: `FEX_SMCCHECKS=none`, `FEX_MULTIBLOCK=1`,
`FEX_X87REDUCEDPRECISION=1`; fewer draws (`r_lod 1`, `r_propsmaxdist 400`, ...: worse); `mat_queue_mode 0` (worse);
`-dxlevel 90` (stays on the main menu); `-vulkan` (aborts at start); Proton 11 ARM64 with `PROTON_USE_WINED3D=1` (3.7 / 5.8
fps).

In the game the first Start press after the map loads does nothing and the next opens the game menu; the D-pad and A work
in it and in the main menu. Touch starts a new game. Save and Load work (a save is `half-life-NNN.sav`; the console prints
`KeyValues::SaveToFile: couldn't open file "save/half-life-011.sav.kv"`, which does not stop the load). Audio plays.

As a profile. `profiles/400.json` ships the route (`duodeck-linux-scout`) and the FEX settings only; the launch options
hold nothing but what a test needs. Checked on 2026-12-02 in the opening cell, A (the profile) and B (no profile, Steam
Linux Runtime), launch options `pwrap.sh %command% -condebug +map testchmb_a_00` in both, the windows being cell closed
and portals open twice (fps, with the slowest 5 % of frames in ms):

| Run | fps in the three windows | Slowest 5 % |
|---|---|---|
| B | 14.6, 4.6, 4.5 | 88, 285, 268 ms |
| B | 14.6, 4.9, 4.8 | 90, 269, 286 ms |
| A | 16.8, 6.5, 6.5 | 67, 162, 162 ms |
| A | 16.7, 6.1, 6.2 | 63, 221, n/a |
| A | 15.6, 5.9, 6.0 | 80, 199, 184 ms |

Means: A 16.4 / 6.2 / 6.2, B 14.6 / 4.8 / 4.7, so the profile gives about 12 % more cell closed and 30 % more where
portals are open. The runs came in two sessions: the B runs and one A, then the other two A runs about 1 h 45 min
later. The second started with the backlight at 1002 of 1666 and showed a total CPU use about 20 points higher; its A
runs match the first. Two more runs, the first game start after a Steam restart (one A, one B), were
slower to load and are left out: the A caught its first window while the map was loading, and the B ran 11.9 / 5.4 /
4.0. The third window of one A run has no frame count of the game's own, so the visible rate (6.2) is used. The launch
records show the FEX app config (`Multiblock:1`, `ThunksDB GL:1`) and the variables from the profile
(`FEX_THUNKHOSTLIBS`, `FEX_TSOENABLED=0`, `mesa_glthread=true`); the B runs wrote no launch record. `portal/save` (24 files in the guard)
and the cloud copy of `config.cfg` were identical afterwards. The overlay level was not recorded in these runs; the
capture at the start of the second session shows none in Steam's own screens.

Menus, gamepad, saves (2026-12-01, the route with the lower settings, run from `portalbench/` so the account's `portal/save` was not
written). Touch on "New game" and "Start new game" starts `testchmb_a_00`. The D-pad and A move and press in the
main menu. In the game the first Start press after the map loads did nothing and the next one opened the game menu
(Resume, Save, Load, New game, ...); D-pad and A moved through it. Save Game, with the new-save row tapped and then
Save, wrote `half-life-011.sav` and its thumbnail (Portal's saves are named `half-life-NNN`; the number follows the
files already in `portal/save`), and Load Game with that row brought the map back at the saved view in 25 s. The
console printed `KeyValues::SaveToFile: couldn't open file "save/half-life-011.sav.kv"` after the save, which did
not stop the load. Audio: a `Portal` stream plays to the speaker sink, not corked, at 100 %. The `gl` worker
thread is present and Mesa 26.3.1-3.2 is the library mapped. The portal view in this session: 12.8 fps.

Save files and Steam Cloud. A game folder of its own works as for Half-Life: `Portal/portalbench/gameinfo.txt` is
`portal/gameinfo.txt` with `game+game_write portal` changed to `game portal`, so the game reads `portal/` and writes saves,
screenshots and settings into `portalbench/`. The engine takes the first `-game` on the command line, and Steam's is `-game
portal`; a script in the launch option (`script %command%`) that replaces the word `portal` in the arguments with
`portalbench` did it. Two things still reach the account's Steam Cloud: the engine saves `cfg/config.cfg` through Steam's
remote storage, outside the game folder, and Steam's rules no longer match `portal/save/*.tga`, so after the first game
exit Steam removes the thumbnails from the cloud. A test run that must leave the cloud alone has to make
`userdata/<id>/400/remote/cfg` read-only while the game runs (`chattr +i` as root).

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
arguments are launch options on the Steam Linux Runtime, after these variables and `%command%`, with the file copied to
`Portal/portal/cfg/duodeck.cfg` by hand:

```
STEAM_COMPAT_FEX_CONFIG=ThunksDB_GL:1,Multiblock:1 FEX_THUNKHOSTLIBS=/usr/lib/duodeck/fex/HostThunks FEX_TSOENABLED=0 mesa_glthread=true %command% -novid +exec duodeck.cfg +mat_antialias 0 +mat_forceaniso 1 +mat_hdr_level 0 +mat_picmip 2 +r_rootlod 2 +mat_reducefillrate 1 +mat_specular 0
```

A Source game's command line is limited to 512 characters, so the other cvars are in the file, which the engine runs
(`echo DUODECK_CFG_APPLIED` shows in the console log). Cvars that change how materials load (`mat_antialias`,
`mat_hdr_level`, `mat_picmip`, `mat_forceaniso`, `mat_reducefillrate`, `mat_specular`) must stay on the command line.
The file is not part of Steam Cloud and the game does not write it. New game reads its chapter list from the mod folder,
so a game folder of its own needs the `cfg/chapter*.cfg` files of `portal/cfg` copied in. The recipe was checked on the
RG DS on 2026-12-01 as a profile (45.2 / 12.7 / 12.5 and 36.6 / 11.5 / 11.4 fps in the opening cell against
39.6 / 11.1 / 11.5 and 41.8 / 11.3 / 11.2 as launch options), before the shipped profile dropped it.

## GPU clock, memory clock and composition

Balatro's menu (35.5 fps, Proton 11.0 ARM64) is limited by the GPU core, not by clocking, memory or composition.

- **GPU governor.** `simple_ondemand` (the default, 200-800 MHz) sits at 800 MHz for 100 % of samples while a game runs, so
  `performance` changes nothing (35.4-35.6 against 35.4-35.7 fps). The kernel has no `upthreshold` or `downdifferential`
  files, so there is nothing to tune and DuoDeck ships no governor setting.
- **GPU-bound at the top clock.** The fragment queue is busy 97.3 % of the time, and capping the clock gives 13.3 fps at
  300 MHz, 17.7 at 400, 30.9 at 600, 33.3 at 700 and 35.5 at 800. More frames need less work per frame (Balatro's bloom and
  CRT settings).
- **DDR.** The DDR clock is 920 MHz (`clk_scmi_ddr`, owned by firmware over SCMI) and cannot be changed: the kernel has no
  rk3568 DMC driver and the device tree has no dmc node. The traffic in the menu is about 1.1 GiB/s, about 16 % of the
  peak, so bandwidth does not look like the limit.
- **Heat.** Over 8 minutes at the menu the temperatures rose from 65 to 69.4 °C and the frame rate slid from 35.35 to
  35.06 fps. Both zones start throttling at 70 °C; longer sessions were not measured.
- **Composition.** At the menu the main screen scans out Balatro's buffer directly (one plane, AFBC); gamescope does no GPU
  work. The bottom-screen companion uses about 1.6 % of GPU time.

## Steam's screensaver

Steam shows its screensaver over a running game after five minutes without input. Touch input resets that timer. Turn it
off under Settings > Customization, "Show screensavers when playing a game". DuoDeck leaves it on.

## Performance overlay

Quick Access > Performance shows MangoHud's overlay (levels 1 to 4, sized for 640x480). Showing it costs frame rate in
games limited by the GPU: Balatro's menu ran at 33.6 to 33.8 fps with the overlay off and 28.3 fps at level 1. With the
level set to Off there is no cost. Read frame rates with the overlay on as a lower bound.
