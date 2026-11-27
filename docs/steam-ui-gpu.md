# Steam UI on the GPU

**Decision: keep `CEF_GPU=1` (the default).** Steam's web UI (steamwebhelper) draws on the GPU through Panfrost.
`CEF_GPU=0` in `/etc/duodeck/session.conf` switches it back to software rendering (SwiftShader); restart
`steam-session.service` after changing it.

GPU rendering gives the full-screen UI about 1.7 times the frames and video 2.4 times. Games run the same, memory use
is the same or lower, and start-up takes as long. With software rendering, Quick Access over a game blacks out the
rest of the screen. One cost remains: moving through Quick Access itself is about a third less smooth with the GPU.

## Measured

RG DS, Mesa 26.3.1, gamescope 3.17.0, Steam client beta of 2026-11-27, signed in. Four full rounds (GPU off, on, off,
on) and four Quick Access rounds in the same order, each starting from a fresh Steam session. Each window was
15-30 s. Values are one number per round.

| | GPU off | GPU on |
| --- | --- | --- |
| Home, D-pad left and right: frames on screen per s | 3.5, 2.7 | 6.3, 5.4 |
| Home, D-pad: CPU, all 4 cores | 78 %, 77 % | 80 %, 82 % |
| Library, scrolling down and up: frames on screen per s | 5.4, 5.3 | 9.1, 9.1 |
| Library, scrolling: CPU, all 4 cores | 70 %, 71 % | 78 %, 79 % |
| 640x360 video in the UI: frames shown per s | 6.6, 7.0 | 16.5, 16.7 |
| UI idle: CPU, all 4 cores | 13 %, 14 % | 14 %, 13 % |
| UI idle: memory of all user processes (PSS) | 1272, 1277 MB | 1212, 1217 MB |
| UI idle: GPU clock | 800 MHz | 300 MHz |
| Balatro main menu, Steam behind it: game fps | 34.5, 34.5 | 34.4, 34.2 |
| Same: GPU time used by Steam's UI | 0 % | 0 % |
| Same: memory available | 590, 514 MB | 490, 512 MB |
| Quick Access open over Balatro: game fps | 28.6, 28.4 | 28.4, 28.5 |
| Quick Access over Balatro, D-pad up and down: menu frames per s | 12.4 to 22.1, mean 17.7 | 10.9 to 12.7, mean 11.8 |
| Same: game fps | 23.2 | 22.8 |
| Quick Access on the home screen, D-pad: menu frames per s | 40.7, 41.8 | 33.4, 33.4 |
| Same: Xwayland GPU time | 3 % | 14 % |
| Night mode over Balatro: game fps | 20.0, 20.0 | 20.1, 20.0 |
| Cold session start to home screen | 50.0, 50.5 s | 47.8, 46.5 s |
| `duodeck-steam-restart` to home screen | 50.5, 49.7 s | 48.0, 49.2 s |
| Crashes, service restarts, GPU faults | none | none |

- Frames on screen come from gamescope's frame timing (mangoapp's message queue). Menu frames per s are counted with
  `requestAnimationFrame` in the page, because gamescope reports frames of the focused app only.
- GPU time is Panfrost's per-process fdinfo. The GPU clock is the mean of 1 s samples; power was not measured.
- Start-up times are read from screenshots every 2 s, so differences under 2 s mean nothing.
- With a game in front, Steam's UI does no GPU work in either mode, and its page still runs at 60 frames per s.
- Text, library art, the on-screen keyboard, What's New thumbnails and video render correctly in both modes.
- Night mode turns on and off from Quick Access in both modes, and the colour management switch follows it.
- With the GPU off, Quick Access over a game leaves the screen left of the menu black (mean grey 2.8 of 255). With the
  GPU on the game shows there (mean grey 84).

## Quick Access is slower with the GPU

Moving through Quick Access draws about 30 % fewer frames with the GPU, on the home screen and over a game, and uses
about 9 points more CPU on the home screen. Xwayland's GPU time rises from 3 % to 14 % at the same time. The cause was
not investigated. The game's own frame rate does not change.

## Why not switch per game

The flags are read when steamwebhelper starts. Chromium falls back to software only after its GPU process crashes,
and only one way. Switching while a game is focused would mean restarting Steam's UI under the game, which takes about
45 s. The software mode would also bring back the black area beside Quick Access.

## Robustness, GPU on

- Three session stops and starts: each stop took 3.9-5.8 s; the home screen came after 41-46 s, signed in each time.
- Three `duodeck-steam-restart` runs: home screen after 43-45 s, signed in each time.
- Killing the web helper's GPU process: Chromium started a new one on the GPU, and the UI kept drawing.
- Sleep on the home screen (`systemctl suspend`, power key to wake): screens off and session frozen, then back. The UI
  draws normally afterwards.
- Sleep with Balatro at its main menu: 35.3 fps before, 33.4 after. Quick Access opens over it afterwards.
- No kernel GPU messages, no core dumps, no service restarts, no failed units.

## Not verified

- Today's full-screen UI is slower than in the measurement of 2026-11-26 (6 against 17 frames per s on the home
  screen with the GPU). Conditions differed; the cause was not found. The ratio between the modes is about the same
  (1.9 today, 2.1 then).
- On 2026-11-26 Quick Access standing open on the home screen drew 25 frames per s with the GPU and 6 without. Today,
  moving through it, software drew more. That test had no D-pad input and other settings; the two were not
  reconciled.
- The Night mode tint itself: the screenshots do not show it.
- Steam's Media page had no recordings, so a test video was put into the page instead.
