# Running games

What was tried on the RG DS with a signed-in Steam. Anything not listed here is untested.

## Windows games

Force **Proton 11.0 (ARM64)** in the game's properties under Compatibility. The games here were run that way.
Valve's default for them, x86-64 Proton under FEX, is untested with DuoDeck's x86 system.

Before every start of a Windows game with install scripts (most have the Visual C++ redistributable), Steam runs
`iscriptevaluator.exe` through Proton. It starts Wine, finds every step already done in the prefix and exits. Steam
keeps no record of that, so it happens each time. DuoDeck skips that run when the prefix's registry shows every step
as done: `duodeck-steam` copies `/usr/lib/duodeck/proton/user_settings.py` into each Proton folder, and Proton loads
it at start-up. A `user_settings.py` of your own is left alone. A new or changed step, or a kind of step the check
does not know, still runs the evaluator. `PROTON_SKIP_DONE_INSTALLSCRIPTS=0` in `session.conf` turns the skip off.
Balatro on 2026-11-27, from `RunGame` to the game's first frame: 49.5, 60.0 and 53.3 s before, 40.6, 36.8 and 35.3 s
with the skip.

## Where the start of a Windows game goes

Balatro on 2026-11-27, `RunGame` to the first frame, 29 s when the file caches are warm. Seconds after `RunGame`:

| Time | What happens | CPU of the 4 cores |
|---|---|---|
| 0-5 | Steam's launch tasks; the container for the install-script evaluator (pressure-vessel builds its runtime tree) | 70 % |
| 5-8 | Evaluator (skipped, see above); Steam finishes its launch tasks | 86 % |
| 8-13 | The container for the game | 81 % |
| 13-15 | Proton's script, up to `wine steam.exe` | 39 % |
| 15-21 | `wineserver`, `wineboot`, `services.exe`, `explorer.exe`, `rpcss.exe`, Xalia | 58 % |
| 21-28 | `Balatro.exe` to its window | 95 % |
| 28-29 | Window to first frame | 83 % |

Steam's web interface (`steamwebhelper`) uses 5-7 core-seconds in every step except 13-15, and the container, Wine
and the game compete with it for the 4 cores. With the interface frozen the evaluator's
container ran 3.8 s instead of 8.3 s. With cold file caches (`drop_caches`) the start took 46.7 s instead of about 37 s
at the time.

Runs of the same setup differ by 5-10 s and drifted down by about 8 s over an hour of back-to-back starts, so
only alternating pairs say anything. What was tried, in pairs that alternate which side goes first:

| Change | Result |
|---|---|
| Xalia off (`PROTON_USE_XALIA=0`), 8 pairs | First frame 35.0 to 32.1 s on average (3.0 s), faster in 7 of 8 pairs; system CPU time to the first frame 114 to 104 core-seconds, lower in 8 of 8. Not kept: see below. |
| Steam's web interface at idle CPU priority from `RunGame` until the game has a window, 8 pairs | 0.4 s faster on average, between 6.5 s faster and 5.3 s slower. No gain; not kept. |
| `PRESSURE_VESSEL_VARIABLE_DIR` on tmpfs, `run -- true` alone, 3 runs | 1.8 s instead of 2.9 s per container start, but each start leaves a 300-420 MB runtime tree in RAM. Not kept. |
| `PRESSURE_VESSEL_GC_RUNTIMES=0`, same test | 2.3 s instead of 2.9 s, but every start then leaves a 400 MB tree on the card. Not kept. |
| `PRESSURE_VESSEL_GENERATE_LOCALES=0`, same test | No change. |

Xalia lets a gamepad drive the windows of Windows launchers, such as Hotline Miami's, so DuoDeck leaves it on. A game
without a launcher window starts about 3 s sooner with `PROTON_USE_XALIA=0 %command%` as its launch options.

Xalia's CPU use, from a 60 s Direct3D 9 test program (2026-11-29). In a new prefix it did not start within 75 s with
either Proton. In the second start it used 47-72% of one core for its first 10 s with both. After that it used 0-1%
under GE-Proton 11-14 + DuoDeck and 8-10% under Valve's Proton + DuoDeck.

## Direct3D 11 games (DXVK-Sarek)

The default for Windows games is WineD3D (`PROTON_USE_WINED3D=1` in `session.conf`). It runs Direct3D 9 but not 11
on this GPU: in the test program `CreateVertexShader` fails (`docs/panvk-dxvk.md`). A game can opt into DXVK-Sarek
1.14.1 instead, which ran Direct3D 9 and 11 there. Keep **Proton 11.0 (ARM64)** selected and set the launch options to

```
duodeck-sarek %command%
```

`duodeck-sarek` does three things:

- Proton copies its DXVK files into a game's prefix from a fixed folder inside its own install. The wrapper builds a
  copy of Proton's folder out of symlinks in `~/.local/share/Steam/duodeck-sarek/`, with Sarek's `d3d9`, `d3d11` and
  `dxgi` in that folder, and points the launch command at it. Proton's folder and the game's folder are not changed.
  The copy is rebuilt when Proton or Sarek changes, so a Proton update is picked up on the next start.
- It sets `PROTON_USE_WINED3D=0`, overriding the session's value.
- It sets `DXVK_LOG_LEVEL=none` unless you set it: the 32-bit Sarek build crashed at its first log message
  (`DXVK_LOG_LEVEL=info`, also with `PROTON_LOG=1`, which turns DXVK logging on). The ARM64EC build logged from the
  test programs, but DREDGE crashed in Sarek's `dxgi.dll` while creating its device with `DXVK_LOG_LEVEL=info`,
  `DXVK_LOG_PATH` and the HUD set, so DXVK logging is not safe in games either.

Proton then sets the prefix up itself: the next start copies Sarek into it, and without the launch option the next start
copies WineD3D back. Sarek is shipped in the image, in `/usr/share/duodeck/dxvk-sarek` (34 MB, built by
`tools/build-d3dtests.sh`). Proton's x64 and ARM64EC games get Sarek's ARM64EC build, 32-bit games its i686 build.

Tested on 2026-11-26 with the d3d9test and d3d11test programs (`tools/d3dtest`), 12 s each, one prefix switched between
the two settings, while other work ran on the device, so the frame rates are only a rough guide:

| | Without the option (WineD3D) | `duodeck-sarek` |
|---|---|---|
| D3D11, x64 program | fails at `CreateVertexShader` | runs, 38.8 fps, DXVK log `DXVK-Sarek: v1.14.1`, `Mali-G52 r1 MC1` |
| D3D11, ARM64EC program | not run | runs, 44.6 fps |
| D3D11, x64 program, started through Steam's container runtime | not run | runs, 44.0 fps |
| D3D9, x64 program | 43.6 fps | 37.1 fps |
| D3D9, 32-bit program | 54.0 fps | 41.6 fps |
| GPU faults in `dmesg` | none | none |

Limits:

- Direct3D 10 is untested: Proton's own `d3d10core.dll` stays in place, because the Sarek build has no D3D10 part.
- The test programs are not games. Shader-compile stutter and Sarek's missing features (geometry shaders, transform
  feedback) are not covered; see `docs/panvk-dxvk.md`.
- Launchers that Proton drives with its gamepad helper (xalia) need a DXGI display, which Sarek's `dxgi.dll` should
  provide; this was not checked.
- One game has been started through Steam with this option: TIS-100 (see the table of games below).

### Per Direct3D version: `DUODECK_D3D11=sarek`

`duodeck-sarek` applies to the whole prefix, so a Direct3D 9 game would get Sarek's `d3d9` too, which was 15-23 %
slower in the test programs above. `DUODECK_D3D11=sarek` (in `session.conf` for every game, or `DUODECK_D3D11=sarek
%command%` for one) splits by version instead. DuoDeck's `user_settings.py`, which Proton imports before it sets the
prefix up, starts Proton again from a copy of its folder whose DXVK folder holds Sarek's `d3d11` and `dxgi`, and
switches `d3d9` back to Wine's own. A game then gets Sarek when it loads Direct3D 10 or 11 and WineD3D when it loads
Direct3D 8 or 9. It only acts while `PROTON_USE_WINED3D=1`, so `duodeck-sarek` and the `duodeck-components` tools keep
their own choice. The default is still `wined3d`.

Tested on 2026-11-30 with the test programs (`tools/d3dtest`), 20 s runs, one prefix switched between the two settings
for each run, while other work ran on the device:

| | `wined3d` | `sarek` (split) |
|---|---|---|
| D3D11, ARM64EC / x64 / 32-bit program | fails at `CreateVertexShader` | 43.4 / 44.4 / 44.1 fps steady, Sarek's `d3d11` and `dxgi` |
| D3D9, ARM64EC program | 47.1 fps steady | 46.9 fps steady, Wine's `d3d9` ("NVIDIA GeForce 6800"), same frame |
| D3D9, 32-bit program | 52.4-53.4 fps steady | right frame, then no result within 150 s (2 of 2) |

DREDGE (Unity, Direct3D 11, 64-bit) with `DUODECK_D3D11=sarek` and the patched Sarek (`docs/panvk-dxvk.md`) reached its
first screen after about 5 minutes of loading, at feature level 11.1. Its "Begin" prompt did not answer a tap.

The 32-bit Direct3D 9 case keeps `wined3d` the default until it is understood.

Under Valve's Proton, WineD3D tells games the GPU is an "NVIDIA GeForce 6800" (vendor 0x10de, driver `nvd3dum.dll`);
GE-Proton reports "Mali-G52 r1 MC1 (Panfrost)" (vendor 0x13b5). Mesa's driver reports ARM's vendor ID with no
device ID, which is not in Wine's GPU list. Valve's WineD3D then guesses from the `Mesa` vendor string, finds no match,
and falls back to the NVIDIA card for the feature level (9_3). GE-Proton keeps the driver's own name. Only the name
and IDs differ. Both builds report the same 1489 MB of video memory, shader model 3.0, the same driver workarounds and
the same rendered frame. Tested on 2026-11-29 with the d3d9test program, 4 alternating 15 s runs per build: 64-bit,
46.7-46.9 fps steady with Valve's Proton against 46.5-46.8 with GE-Proton. 32-bit, 18.5-18.7 ms median frame time
for both. Direct3D 10 and 11 fail at `CreateVertexShader` with either name. A game that picks settings or code paths
from the vendor ID will see an old NVIDIA card under Valve's Proton.

## Linux games (x86)

Steam runs them under its FEX tool. The tool needs an x86 system, which DuoDeck builds from Arch Linux packages
(`tools/build-fex-rootfs.sh`) and ships as a 171 MB compressed image. Its Mesa (`packages/fex-mesa`) has Panfrost as
its only driver, so an x86 game draws on the GPU or fails at start; Arch's x86 Mesa would fall back to drawing on the
CPU.

How Steam starts a Linux game depends on the game:

- A game that asks for a Steam Linux Runtime (VVVVVV asks for 3.0, Hotline Miami for 1.0) goes through FEX and then
  that runtime's container. Forcing a runtime under Compatibility does the same.
- A game that asks for none gets Steam's "native" setting: Steam starts its x86 program directly, with no FEX in the
  command. Into the Breach is such a game. Without help that program cannot run on an arm64 system,
  and the game ends at once.

DuoDeck registers a kernel handler for x86 and x86-64 programs (`/usr/lib/binfmt.d/duodeck-fex.conf`), so the
"native" setting works with no setting per game. The handler, `/usr/lib/duodeck/fex-binfmt`, runs the program
under Steam's FEX with the same x86 system. Old games built for Steam's first runtime (scout) need libraries this
system lacks, such as 32-bit SDL2, fontconfig and OpenAL. When Steam Linux Runtime 1.0 is installed, the handler also
offers scout's libraries, but only those the system does not have, so it never replaces a newer one. They are
linked in `~/.local/share/duodeck-fex/legacy`. Half-Life: Blue Shift's 32-bit program started this way; without
scout's libraries it stopped at once because 32-bit SDL2 was missing.

Limits of the handler:

- It runs x86 programs for the `steam` user only. For root and other users an x86 program still fails, now with a
  message. arm64 programs are not affected.
- Without Steam's FEX tool (app 3127680) or the x86 system it stops at once with a message.
- Games that ask for a runtime keep Steam's own chain: FEX starts the programs inside it itself, and the handler is
  named so that FEX does not hand them to the kernel.
- Forcing Steam Linux Runtime 1.0 under Compatibility is still an option for a game that fails this way.

Hotline Miami's Linux version reaches its main menu this way, but its controller does not work, so use
Proton 11.0 (ARM64) for it. At the main menu:

| | Proton 11.0 ARM64 | Linux version under FEX |
|---|---|---|
| Frame rate | 60 fps | 39-41 fps |
| Controller | works | no |
| CPU, all four cores | 81 % | 49-51 % |
| Memory of Steam and the game | 1637 MB | 1420-1469 MB |
| Play to launcher window | 86-90 s (about 7 min the first time) | 46-56 s |

The controller fails because the game opens the first joystick device, `/dev/input/js0`. On DuoDeck that is the
handheld's own stick, which is hidden from games; Steam's controller is `js2`. Other games that open `js0` directly
would be affected the same way. In a test with Steam's controller placed at `js0`, the game opened it but its menu
still did not move.

The Linux version's launcher ignores the buttons: tap **Start** on the top screen.

Under Proton, a launcher window like this one is driven by Proton's gamepad helper, xalia. xalia asks Direct3D
(DXGI) for the screen, and with DXVK there is none, because DXVK rejects this GPU (`docs/panvk-dxvk.md`): xalia
exits with "No displays available" and the launcher ignores the buttons. DuoDeck's `session.conf` sets
`PROTON_USE_WINED3D=1`, so Proton uses WineD3D instead. With that set as a launch option
(`PROTON_USE_WINED3D=1 %command%`), xalia stayed running on 2026-11-26 and the D-pad moved its cursor between
the launcher's options and buttons, and A on **Start** started the game.

Hotline Miami on Proton 11.0 ARM64 in the first tutorial room (2026-11-26, 20 s each):

| | Frame rate | Slowest 5 % | Game GPU busy |
|---|---|---|---|
| Tutorial dialog | 24.4 fps | 57 ms | 25 % |
| Room, standing | 26.9 fps | 52 ms | 27 % |
| Room, walking with the D-pad | 26.6 fps | 52 ms | 26 % |
| Room, Quick Access open | 25.9 fps | 55 ms | 10 % (gamescope 24 %) |

Its main menu holds 60 fps, but in the game the engine's main thread uses a whole core (93 %). The GPU is not the
limit.

Hotline Miami's main menu on 2026-11-27 and 28 (Proton 11.0 ARM64, launcher at 640x480, 40 s runs): 58.1-59.6 fps
from the game, slowest 5 % 21-25 ms, and 52-56 different frames per second on screen. That is the screen's 60 Hz,
so the menu has nothing left to gain; in a level the engine's main thread is the limit (above). The game is OpenGL
(PhyreEngine), not Direct3D, so WineD3D settings do not apply to it. Its render thread uses 80 % of a core, about
a quarter of it in the kernel (memory mapping, unmapping and page faults 14 %, GPU driver calls 8 %); the GPU is
34 % busy. What was tried, in alternating runs:

| Change | Result |
|---|---|
| Mesa's GL worker thread (`mesa_glthread=true %command%`), 2 runs against 3 | 57.2 and 58.5 fps against 58.1-59.2. Panfrost does not start the thread in Mesa 26.3.1: no `gl` thread in the game, and glmark2 scored the same with and without it (1035-1052). |
| Xalia paused (`SIGSTOP`) while the game runs, 3 pairs of 30 s | 59.5-60.1 fps paused, 59.3-60.5 running. Xalia uses about a tenth of a core for as long as the game runs; pausing it lowered the use of all four cores from 81-83 % to 77-78 %. |
| FEX's x86 memory ordering off (`FEX_TSOENABLED=0`) | No gain (earlier test). |

FEX can also pass OpenGL calls to the handheld's native driver. Launch option
`STEAM_COMPAT_FEX_CONFIG=ThunksDB_GL:1 %command%` turns that on. In this menu it gained 1-3 fps, so DuoDeck leaves
it off.

## FEX's code cache

Proton 11.0 (ARM64) runs a game's x86 code through FEX and keeps what FEX translates between starts: Proton turns
FEX's disk cache on, and FEX stores it in `steamapps/shadercache/<appid>/fex-emu/DiskCache/`. One file per game,
FEX version and FEX setting combination, at most 1 GiB each; folders from older FEX versions are removed when a game
starts. Balatro's is 102 MB after many runs, 17 MB after one start from empty.

Balatro on 2026-11-27, three to five runs each:

| | No cache (`FEX_DISKCACHE=0`) | Empty cache | Cache from earlier runs |
|---|---|---|---|
| Translation time to first frame | 3.4-4.6 s | 4.0 s | 0.6-0.9 s |
| Game CPU to first frame | 6.1-7.2 s | 8.1-8.3 s | 3.9-4.4 s |
| Translation time, first minute | 10.6-12.2 s | 6.3-6.5 s | 2.4-3.1 s |
| `RunGame` to first frame | 38-48 s | 39-42 s | 32-51 s |
| Main menu | 34-36 fps | 36 fps | 35-36 fps |

The time to the first frame does not change: most of it passes before the game's process starts (Steam, the
container, Wine), and the game is not waiting on translation after that.

Linux games run under Steam's FEX tool, an older FEX without this disk cache. Its experimental code cache
(`FEX_ENABLECODECACHINGWIP=1`) compiled the container's tools ahead of time in a Hotline Miami test but not the game,
and made no measurable difference to the start; DuoDeck leaves it off. Turning off FEX's x86 memory ordering
(`FEX_TSOENABLED=0`) saved Balatro 4-6 % CPU in the menu with no gain in frame rate; DuoDeck leaves it on.

## Java games (Mindustry)

A Java game packaged with packr (a small launcher, its `.json` and a bundled Java) ships Java for x86-64 only.
DuoDeck can run the game's own jar with Arch's arm64 Java instead. This is opt-in per game: set its launch options to

```
duodeck-java %command%
```

`duodeck-java` reads the class path, main class and Java options from the launcher's `.json` and runs them with the
system's Java of the same major version (Java 25 for Mindustry 160.8). The game's files are not changed.

Some of the game's native parts exist only for x86-64. The `duodeck-java-natives` package
(`packages/duodeck-java-natives`) builds arm64 replacements into one jar that goes first on the class path:

- Arc's SDL library (`libsdl-arcarm64.so`), the glue between Mindustry's engine and SDL, built from Arc's sources at
  the version Mindustry 160.8 uses. Without it the game cannot open a window.
- A stand-in for the Steam library's entry class. Valve ships no arm64 `libsteam_api.so`, so the real one fails;
  Mindustry then shows a Steam error at every start, writes a `steam-error-log-*.txt` into its folder and leaves
  copies of the x86 libraries in `/tmp`, the home folder and its own folder. With the stand-in it sees Steam as not
  running and starts quietly.

Mindustry asks for no compatibility tool, but with Steam Linux Runtime 1.0 installed Steam starts it inside that
runtime through FEX. `duodeck-java` drops those steps and runs Java directly under Steam's reaper; playtime and the
controller configuration still apply.

Mindustry opens a 900x700 window and lays out its interface for that. gamescope's X screen is the handheld's
640x480, so the window's edges were outside the screen, where the pointer cannot reach (the bottom row with Back and
OK), and at a window of 640x480 with the interface at 100 % the logo covers Play and texts in the game are cut off.
`duodeck-java` passes the screen size to Mindustry (`-width 640 -height 480`) and, once, sets the interface scale
(Settings > Graphics > UI Scale) from 100 % to 70 %, which fits the game's own 700 lines into 480. A scale set back to
100 % afterwards stays.

Start time. The first start records which classes the game loads. Java writes the record when the game quits from
its own Quit button, which takes about 23 s that once (Steam shows the game as running meanwhile); Steam's Exit Game
ends Java before it writes anything, so the next start records again. From the record Java builds an AOT cache in
`~/.cache/duodeck-java` (67 MB, about 45 s at low priority, outside Steam), which later starts load from. A new record
is made when the game or Java changes; `DUODECK_JAVA_AOT=0 duodeck-java %command%` turns this off. Mindustry 160.8 on
2026-11-28, the game's own "Total time to load":

| Start | Total time to load |
|---|---|
| Without the cache (outside Steam, 2 runs) | 54.6-57.6 s |
| First start through Steam, recording | 41.5-43.0 s (2 runs) |
| With the cache, through Steam | 22.7 s |
| With the cache, outside Steam (2 runs, earlier one-step cache) | 21.5-31.9 s |
| Alternating without/with the cache, outside Steam, idle device (3 runs each) | 62.0-62.8 s without, 34.5-38.6 s with |

The alternating runs are the fair comparison: the cache cuts the load by about 40 %. The single 22.7 s start through
Steam was not reproduced.

Mindustry at its main menu and in the game, through Steam:

| Screen | Frame rate | Slowest 5 % | GPU busy | CPU, all cores |
|---|---|---|---|---|
| Main menu (3 runs, 900x700 window before the size fix) | 58.0-60.0 fps | 17 ms | 38-39 % | 27-34 % |
| Ground Zero, first sector (3 runs) | 55.2-59.3 fps | 20-23 ms | 43-45 % | 53-63 % |

The game's main thread uses 77-83 % of one core in the game; Java's compiler threads settle down over the first
minute, and the frame rate rises with them. The gamepad works through Steam's template for the game: D-pad and left
stick move, the right stick moves the pointer, the right trigger clicks.

What you give up: everything that needs the Steam library: achievements, the Workshop, Steam multiplayer and
friends. Saves stay in the game's `saves` folder and Steam Cloud still syncs them, as Steam does that itself.

## LÖVE games (Balatro)

A LÖVE game for Windows is one `.exe` with the game data appended. DuoDeck can run that data with Arch's own
arm64 LÖVE instead of Proton. This is opt-in per game: set its launch options to

```
duodeck-love %command%
```

Keep a compatibility tool selected so that Steam downloads the Windows files. Nothing is copied or changed in the
game's folder.

Balatro 1.0.1o at its main menu on the RG DS, same graphics settings:

| | Proton 11.0 ARM64 | `duodeck-love` |
|---|---|---|
| Frame rate | 35 fps | 36 fps |
| Play to main menu | 70-100 s | 40-50 s |
| CPU, all four cores | 44 % | 24 % |
| Memory of Steam and the game | 1631 MB | 1315 MB |
| Temperature | 70 °C | 65 °C |

What you give up: Steam achievements, and Steam Cloud. Saves start empty in `~/.local/share/love/Balatro`,
separate from the Proton and Cloud save.
The sticks, the triggers and touch have not been tested.

In a run, with a hand on screen (2026-11-26, 20 s each):

| | Proton 11.0 ARM64 | `duodeck-love` |
|---|---|---|
| Hand on screen | 18.2 fps | 32.6 fps |
| Hand on screen, Quick Access open | 17.6 fps | 30.0 fps |
| While a played hand scores (10 s) | 16.6 fps, slowest 5 % over 110 ms | not measured |
| Game's main thread | 95 % of one core | 96 % of one core |
| GPU busy, game | 49-51 % | 53 % |

In a run the game's main thread is the limit, not the GPU: under Proton, the game's x86 code runs through FEX. The
two columns are not the same settings. The Proton save has bloom 2 and CRT 100. The `duodeck-love` save was new: a
new install's defaults, and its tutorial dimmed the screen.

The frame rate depends on Balatro's own graphics settings, not on how it runs. With bloom 2 and CRT 100 it is
about 36 fps; with a new install's defaults (bloom 1, CRT 70) the native version held 60 fps.

### Balatro's frame rate: render at a lower resolution

With bloom 2 and CRT 100 Balatro's menu is limited by the GPU's fragment work (93 % busy at 800 MHz), so the frame
rate follows the number of pixels drawn. A per-game resolution override in Steam makes the game draw at a smaller
size; gamescope scales the result to the screen with a display plane, without GPU work. Main menu, Proton 11.0 ARM64,
30 s runs on 2026-11-27 and 28:

| Game resolution | Frame rate | Median frame | Slowest 5 % |
|---|---|---|---|
| Default (640x480) | 34.6-35.6 fps (5 runs) | 27.9 ms | 29.6-30.8 ms |
| 576x432 | 39.9-40.0 fps (2 runs) | 23.6-24.2 ms | 28.8-28.9 ms |
| 640x360 | 39.8 fps (1 run) | 23.9 ms | 30.7 ms |
| 512x384 | 46.2-46.5 fps (2 runs) | 19.1-19.3 ms | 28.7-29.1 ms |
| 480x360 | 58.7-59.6 fps (2 runs) | 16.4-16.5 ms | 18.6-19.6 ms |

480x360 reaches the screen's 60 Hz; the GPU is still 85 % busy and the game's main thread uses 75 % of one core.
The picture is softer. Steam's own menu (Properties > General > Maximum Game Resolution) offers only preset sizes,
and none of them is 4:3 and smaller than 640x480; the closest is 640x360, a 16:9 picture. The 4:3 sizes above were
set through Steam's client interface (`SteamClient.Apps.SetAppResolutionOverride`). Balatro stores the size it ran
at in its `settings.jkr` and writes it again at every start, so going back to the default restores 640x480.

`duodeck-res` sets the same size from a launch option, without the client interface:
`duodeck-res 480x360 %command%`. It sets the size of the game's X server through gamescope before the game starts and
puts the old size back when the game exits. Checked on 2026-11-28 with Balatro: the game's server reported 480x360
within 0.1 s, before the game started, and 640x480 again after it exited.

Lowering bloom and CRT in Balatro's own settings is the other lever (60 fps with a new install's defaults).
Panfrost's compressed-buffer packing (`PAN_MESA_DEBUG=forcepack %command%`) did not help: 35.5-35.6 fps in 3 runs
against 34.6-35.6 without it, same GPU load.

## Games tried for the first time

Games from the library that had never been played (no play time, no Steam Cloud files on the device), installed and
started on 2026-11-27 and 28. Frame rates are 20 s runs at 640x480 output; "slowest 5 %" is the 95th percentile frame
time. One run per row unless a range is given.

| Game | Version and how it runs | Result | Menu | In the game | Limit | Best setting |
|---|---|---|---|---|---|---|
| VVVVVV | Linux x86-64, FEX (Steam picks Steam Linux Runtime 3.0) | Runs; gamepad works | 60.1 fps, slowest 5 % 17 ms | 60.1 fps in the first room, 17 ms | None; GPU 18 % at 200 MHz, a third of the CPU | As installed |
| Into the Breach | Linux x86-64 (OpenGL), FEX through DuoDeck's x86 handler (Steam's "native" setting) | Runs with no tool selected; before the handler it exited at once | 59.1-59.3 fps, slowest 5 % 18 ms (3 runs; draws at 1280x720, its smallest size) | Not tested | GPU 37 % | As installed |
| TIS-100 | Windows (Unity, Direct3D 11), Proton 11.0 ARM64 | Runs; play needs the on-screen keyboard (Steam + X) | 3.6-4.1 fps with WineD3D; 54.0-58.3 fps, 32-33 ms with `duodeck-sarek` (4 runs; 57-60 fps reach the screen) | 59.6 fps with `duodeck-sarek`, a program running | WineD3D's command thread (72-83 % of a core) | Proton 11.0 (ARM64) and `duodeck-sarek %command%` (set) |
| Titan Souls | Windows only (OpenGL), Proton 11.0 ARM64 | Runs; gamepad works | 44.3-45.7 fps, 25-29 ms (3 runs) | 36.4 fps, 36 ms in the first area | Game's main thread, 86 % of a core, mostly x86 code under FEX | `FEX_TSOENABLED=0 %command%`: 48.3-48.4 fps at the title (2 runs); not checked in the game |
| Half-Life: Blue Shift | Linux 32-bit (GoldSrc), FEX | Runs; the gamepad does not move the main menu, touch does | 41.2 fps, 30 ms | 11.4 fps, 194 ms on the opening tram ride | Game's main thread, 92 % of a core; 78 % of its samples are translated x86 code and none are in the native GL driver, so the game's 32-bit x86 Mesa runs under FEX | None found |
| Mindustry | Linux (Java 25); its jar on DuoDeck's arm64 Java (`duodeck-java %command%`). Its own x86 Java under FEX crashes while loading (5 of 5) | Runs; gamepad works | 58.0-60.0 fps, slowest 5 % 17 ms (3 runs) | 55.2-59.3 fps, 20-23 ms in Ground Zero (3 runs) | Game's main thread, 77-83 % of a core | `duodeck-java %command%` (set) |

What did not work:

- Half-Life: Blue Shift with FEX's OpenGL pass-through (`STEAM_COMPAT_FEX_CONFIG=ThunksDB_GL:1 %command%`) exited
  after 46 s without a window. The Windows version under Proton 11.0 ARM64 stops with "Failed to create SDL Window,
  unsupported video mode".
- Mindustry on its bundled x86 Java, with each of these, crashed the same way or did not load:
  `-XX:-UseCompactObjectHeaders`, `-XX:TieredStopAtLevel=1`, `FEX_MULTIBLOCK=0` (crashed); `FEX_SMCCHECKS=full` and
  `-Xint` (no crash, but too slow to finish loading in 5 and 7 minutes); Steam Linux Runtime 1.0 forced (crashed). It
  runs on arm64 Java instead (Java games, above).
- Risk of Rain (2013) and Evil Genius ask to accept a licence agreement before installing; they were not installed.

The first start of some games shows a Steam notice first (On-Screen Keyboard, Magnifier Tool) that waits for A.

FEX's x86 memory ordering (`FEX_TSOENABLED=0` turns it off) keeps multithreaded x86 code correct; without it a game
can crash or misbehave, so it stays a per-game choice. DuoDeck leaves it on.

## GPU clock, memory clock and composition

Balatro's menu (35.5 fps, Proton 11.0 ARM64) is limited by the GPU core, not by clocking, memory or composition.
Measured on 2026-11-27 at the main menu, 60 s runs:

- **GPU governor.** `simple_ondemand` (the default, 200-800 MHz) sits at 800 MHz for 100 % of 10 Hz samples while a
  game runs, so `performance` changes nothing: 35.4-35.6 fps with `performance`, 35.4-35.7 with `simple_ondemand`
  (3 alternating runs each). The GPU idles at 200 MHz when nothing draws (Hotline Miami's launcher: 100 % of samples).
  The kernel has no `upthreshold` or `downdifferential` files, so there is nothing to tune; DuoDeck ships no governor
  setting.
- **The game is GPU-bound at the top clock.** Balatro's fragment queue is busy 97.3 % of the time. Capping the GPU
  clock gives 13.3 fps at 300 MHz, 17.7 at 400, 30.9 at 600, 33.3 at 700 and 35.5 at 800: the frame rate follows the
  clock closely (600 and 700 MHz ran 5-14 % faster than a straight line, unexplained). The only way to more frames here is less work per frame (Balatro's bloom and CRT settings), not a clock
  setting.
- **DDR.** The DDR clock is 920 MHz (`clk_scmi_ddr`, owned by firmware over SCMI) and never changes: 921 M DFI cycles
  per second idle and in every run. The kernel has no rk3568 DMC driver (`CONFIG_ARM_RK3399_DMC_DEVFREQ` binds only
  rk3399) and the device tree has no dmc node, so userspace has no way to change it. The traffic is low: about
  1.1 GiB/s in the menu (`perf stat -a -e rockchip_ddr/read-bytes/,rockchip_ddr/write-bytes/`), most of it Steam,
  gamescope and the companion; Balatro itself adds about 15 MiB per frame. The traffic is about 16 % of the peak of a 32-bit bus at this clock (the bus width was not read), and the frame rate
  follows the GPU clock, so memory bandwidth does not look like the limit.
- **Heat.** Over 8 minutes at the menu the GPU and CPU temperatures rose from 65 to 69.4 °C and the frame rate
  slid from 35.35 fps in the first minute to 35.06 in the last. Both zones start throttling at 70 °C and
  neither `cooling_device` left state 0 in 8 minutes; longer sessions were not measured.
- **Composition.** At the menu the main screen scans out Balatro's buffer directly (one plane, Cluster1, AFBC);
  gamescope does no GPU work. The companion on the bottom screen uses about 1.6 % of GPU time.
- **Not measured.** Power: the device was on the charger with a full battery, and the battery current reading
  (6-8 mA) does not show the load. Hotline Miami's menu: its launcher needs Start, and the Proton variant that
  reaches the menu needs a compatibility-tool change.

## Steam's screensaver

Steam shows its screensaver over a running game after five minutes without input. Touch input resets that timer.
Turn it off under Settings > Customization, "Show screensavers when playing a game". DuoDeck leaves it on.

## Performance overlay

Quick Access > Performance shows MangoHud's overlay (levels 1 to 4, sized for 640x480). Showing it costs frame
rate in games limited by the GPU: on 2026-11-27, Balatro's menu ran at 33.6 to 33.8 fps with the overlay off and
28.3 fps at level 1, measured over 20 s runs in alternating order. Those runs paused the overlay's own drawing, so
the real cost is larger. With the level set to Off there was no cost: 33.9 fps without the overlay process at all.
Read frame rates with the overlay on as a lower bound.
