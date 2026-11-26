# Running games

What was tried on the RG DS with a signed-in Steam. Anything not listed here is untested.

## Windows games

Valve's default for them, x86-64 Proton under FEX, has not worked here yet. Force **Proton 11.0 (ARM64)** in the
game's properties under Compatibility.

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
Playing a hand, the sticks, the triggers and touch have not been tested.

The frame rate depends on Balatro's own graphics settings, not on how it runs. With bloom 2 and CRT 100 it is
about 36 fps; with a new install's defaults (bloom 1, CRT 70) the native version held 60 fps.

## Steam's screensaver

Steam shows its screensaver over a running game after five minutes without input. Touch input resets that timer.
Turn it off under Settings > Customization, "Show screensavers when playing a game". DuoDeck leaves it on.
