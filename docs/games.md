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
| Xalia off (`PROTON_USE_XALIA=0`), 8 pairs | First frame 35.0 to 32.1 s on average (3.0 s), faster in 7 of 8 pairs; system CPU time to the first frame 114 to 104 core-seconds, lower in 8 of 8. **Kept.** After the change, three starts took 30.2, 28.8 and 30.5 s. |
| Steam's web interface at idle CPU priority from `RunGame` until the game has a window, 8 pairs | 0.4 s faster on average, between 6.5 s faster and 5.3 s slower. No gain; not kept. |
| `PRESSURE_VESSEL_VARIABLE_DIR` on tmpfs, `run -- true` alone, 3 runs | 1.8 s instead of 2.9 s per container start, but each start leaves a 300-420 MB runtime tree in RAM. Not kept. |
| `PRESSURE_VESSEL_GC_RUNTIMES=0`, same test | 2.3 s instead of 2.9 s, but every start then leaves a 400 MB tree on the card. Not kept. |
| `PRESSURE_VESSEL_GENERATE_LOCALES=0`, same test | No change. |

Xalia lets a gamepad drive the windows of Windows launchers. DuoDeck's `user_settings.py` turns it off; set
`PROTON_USE_XALIA=1` in a game's launch options (or in `session.conf`) to start it for that game.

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
  (`DXVK_LOG_LEVEL=info`, also with `PROTON_LOG=1`, which turns DXVK logging on). Set `DXVK_LOG_LEVEL=info` for
  64-bit games to get DXVK logs (`DXVK_LOG_PATH=<folder>`).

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
- No game was started through Steam with this option; the wrapper was run with Steam's command line by hand.

## Linux games (x86)

Steam runs them under its FEX tool. The tool needs an x86 system, which DuoDeck builds from Arch Linux packages
(`tools/build-fex-rootfs.sh`) and ships as a 303 MB compressed image.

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
