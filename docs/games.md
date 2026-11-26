# Running games

What was tried on the RG DS with a signed-in Steam. Anything not listed here is untested.

## Windows games

Force **Proton 11.0 (ARM64)** in the game's properties under Compatibility. The games here were run that way.
Valve's default for them, x86-64 Proton under FEX, is untested with DuoDeck's x86 system.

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

## Steam's screensaver

Steam shows its screensaver over a running game after five minutes without input. Touch input resets that timer.
Turn it off under Settings > Customization, "Show screensavers when playing a game". DuoDeck leaves it on.
