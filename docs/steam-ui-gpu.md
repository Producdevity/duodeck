# Steam UI on the GPU

**Decision: keep `CEF_GPU=1` (the default).** Steam's web UI (steamwebhelper) draws on the GPU through Panfrost.
`CEF_GPU=0` in `/etc/duodeck/session.conf` switches it back to software rendering (SwiftShader); also clear
`WEBHELPER_EXTRA_ARGS`, and restart `steam-session.service` after changing it.

GPU rendering gives the full-screen UI 1.7 to 2.2 times the frames and video 2.4 times. Games run the same, memory use
is the same or lower, and start-up takes as long. With software rendering, Quick Access over a game blacks out the
rest of the screen. One cost remains: moving through Quick Access itself is about a third less smooth with the GPU.

**Decision: run the web helper with `--use-angle=gles`** (`WEBHELPER_EXTRA_ARGS` in `session.conf`). Chromium then
draws through OpenGL ES instead of desktop OpenGL. The home screen gains about 8 % frames, the library and Quick
Access on the home screen about 6 %. Over a game the change stays inside the spread. No other switch tested beat
the spread on more than one screen. See [Web helper flags](#web-helper-flags).

## Measured

RG DS, Mesa 26.3.1, gamescope 3.17.0, Steam client beta of 2026-11-27, signed in. Four full rounds (GPU off, on, off,
on) and four Quick Access rounds in the same order, each starting from a fresh Steam session. Each window was
15-30 s. Values are one number per round.

| | GPU off | GPU on |
| --- | --- | --- |
| Home, D-pad left and right: frames on screen per s | 6.1, 6.4 | 14.3, 13.0 |
| Home, D-pad: CPU, all 4 cores | 78 %, 77 % | 80 %, 82 % |
| Library, scrolling down and up: frames on screen per s | 5.2, 5.3 | 9.0, 9.0 |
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

- Frames on screen come from gamescope's frame timing (mangoapp's message queue), leaving out each window's first
  frame interval. Menu frames per s are counted with `requestAnimationFrame` in the page, because gamescope reports
  frames of the focused app only.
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

## Against 2026-11-26

On 2026-11-26 the home screen drew 17 frames per s with the GPU. The first version of this page reported about 6;
that number counted the idle gap before the D-pad input started as a frame. Counted correctly, it is 13 to 14.

The remaining drop comes from SteamOS client mode (`STEAMOS=1`), which was off on 2026-11-26. Home screen, D-pad,
GPU on, 30 s per run, each from a fresh session:

| Setting | Frames on screen per s |
| --- | --- |
| Today's defaults | 13.1 to 14.8 (8 runs) |
| Settings of 2026-11-26 (no client mode, no overlay, no start-up movie, UI scale 0.548, no GPU profiling) | 16.5 to 18.1 (3 runs) |
| Today's defaults with `STEAMOS=0` | 15.6 to 16.5 (4 runs) |
| `STEAMOS=0`, `-steampal` only | 15.7, 15.9 |
| `STEAMOS=0`, `-steamos3` only | 13.6, 14.6 |
| `STEAMOS=0`, `-steamdeck` only | 13.9, 14.4 |

- `-steamos3` or `-steamdeck` alone costs about 2 frames per s; the CPU time is spent in the web helper's main
  thread (about 80 % of a core in every setting), so Steam's UI does more work per frame, not more processes.
- `-steampal` alone is free, but Quick Access > Performance then has only an FPS counter, not the overlay level
  slider. Client mode stays on for that slider and the power menu.
- No measurable cost from the hidden performance overlay (mangoapp running, paused or absent), GPU profiling
  (`profiling=1`), UI scale 0.685 against 0.548, or the black start-up movie.
- Today's system with the settings of 2026-11-26 reaches the old figure, so no software update since then costs
  frames.

## Not verified

- On 2026-11-26 Quick Access standing open on the home screen drew 25 frames per s with the GPU and 6 without. Today,
  moving through it, software drew more. That test had no D-pad input and other settings; the two were not
  reconciled.
- The Night mode tint itself: the screenshots do not show it.
- Steam's Media page had no recordings, so a test video was put into the page instead.

## Web helper flags

Measured 2026-11-28, same device and software as above, GPU on. Each run starts a fresh Steam session with the flags
in `WEBHELPER_EXTRA_ARGS`, waits 75 s after sign-in, then measures:

- Home: D-pad left and right, 30 s. Library: All Games, D-pad down and up, 30 s. Frames on screen per s, from
  gamescope.
- Quick Access on the home screen: D-pad, 20 s. Frames on screen per s, and `requestAnimationFrame` in the menu.
- Quick Access over Balatro at its main menu: game fps with the menu open and still, then game fps and menu
  frames while moving through the menu.

Per-thread CPU and per-process GPU time were sampled in the same windows. The absolute numbers are a little below the
tables above, which ran without those samplers; compare within this section only. Variants were run alternating with
their reference.

### Where the frame time goes

Home screen, D-pad, default flags. The four cores are 83-85 % busy.

- The web helper's GPU process main thread is busy 97 % of the time (Chrome trace). Each frame draws about 12
  render passes at about 3 ms each, waits 6-7 ms for vsync parameters from X, and flushes tile raster. Inside it,
  about 35 % is kernel time (Panfrost job submission and buffer object create, map and unmap), 27 % Mesa, 16 % Skia
  and 7 % ANGLE.
- The page's main thread is busy 74 %. One main frame takes about 67 ms; 42 ms of that is style recalculation that
  Steam's own scripts force inside animation-frame callbacks. In the library it is busy 98 %.
- From a frame reaching the GPU process to its swap takes 130-140 ms, so the GPU process is what limits the frames
  on screen.
- The render passes come from Steam's CSS: 12 backdrop blurs (two of 8 px over large areas, ten of 100 px),
  13 elements with blur, saturate and brightness filters, 11 multiply blends, 3 masks and 44 opacity groups on the
  home page. Command-line switches cannot change that.
- Quick Access over a game: the game drops from 34 to about 28 fps with the menu open and still, and to about 22 fps
  while moving through it. Balatro's own GPU fragment work then falls from 96 % to 78 % busy while the menu and
  Xwayland take GPU time. gamescope composites the menu on the GPU because the display has one plane that can take
  the menu's AFBC buffer (see `packages/gamescope/README.md`).

### Results

Frames on screen per s, one value per run. QAM is Quick Access.

| Flags | Home | Library | QAM on home | QAM over Balatro: game fps / menu frames |
| --- | --- | --- | --- | --- |
| None (default, desktop OpenGL) | 10.2-11.1, mean 10.6 (7 runs) | 9.1-9.6, mean 9.3 | 18.0-19.3, mean 18.7 | 21.7-22.9, mean 22.4 / 8.9-9.6 (4 runs) |
| `--use-angle=gles` | 11.0-11.9, mean 11.4 (10 runs) | 9.4-10.7, mean 9.9 | 19.2-20.7, mean 19.8 | 22.5-22.9, mean 22.7 / 8.9-10.7 (7 runs) |
| `--use-gl=egl` | 5.8 | 5.0 | 7.4 | Chromium falls back to software (SwiftShader) |
| `--disable-frame-rate-limit` | 8.9 | 6.7 | 13.5 | CPU 93 %; worse |
| `--use-angle=gles` and `mesa_glthread=true` | 11.8 | 10.0 | 19.8 | |
| `--use-angle=gles` and `--disable-gpu-vsync` | 11.2 | 10.0 | 19.3 | 21.9 / 10.2 |
| `--use-angle=gles` and `--disable-smooth-scrolling` | 11.6 | 9.9 | 20.3 | |
| `--use-angle=gles`, web helper at nice -5 | 11.2 | 9.7 | 18.0 | |
| `--use-angle=gles` and `--disable-gpu-rasterization` | 11.5-13.3, mean 12.1 (4 runs) | 9.5-10.1, mean 9.8 | 20.0-20.9, mean 20.5 | 22.4, 22.4 / 11.1, 11.5 (2 runs) |
| same, plus `--num-raster-threads=3` | 11.5 | 9.8 | 19.9 | |
| same, plus `--enable-zero-copy` | 11.2 | 9.7 | 20.6 | |

`mesa_glthread=true` on the default flags gave 11.1 on the home screen, inside the spread.

Quick Access on the home screen straight after start-up (no library page behind it), three alternating pairs:

| Flags | Frames on screen | Menu frames | QAM over Balatro, still: game fps | Moving: game fps / menu frames |
| --- | --- | --- | --- | --- |
| `--use-angle=gles` | 27.2, 29.0, 28.1 | 32.9, 33.2, 32.2 | 28.3, 27.9, 27.7 | 22.7, 22.2, 23.5 / 9.2, 10.1, 9.4 |
| `--use-angle=gles` and `--disable-gpu-rasterization` | 29.7, 31.3, 29.6 | 36.2, 36.4, 35.8 | 28.0, 27.9, 27.4 | 21.9, 22.4, 22.5 / 9.2, 10.3, 11.6 |

- ANGLE on OpenGL ES is the only change that beat the spread on the home screen, and it is not worse anywhere.
- CPU raster (`--disable-gpu-rasterization`) on top of it beats the spread only for Quick Access on the home screen
  (about 10 % more menu frames). The home screen and the library stay inside the spread, and over a game it changes
  nothing. It is not shipped: it helps one screen only, and in a single robustness run with it video showed 18.8
  frames per s and the home screen 11.9 (19.4 and 12.9 without it). It rendered correctly and survived the same
  GPU process kill and sleep checks.
- Steam's Reduce Motion setting (Accessibility) made no difference on the home screen (on 11.6, 12.6; off 12.7,
  12.3) or in the library.
- CPU use of all four cores stays within 2 points of the default flags in every window (home 82 %, library 79 %).

### Robustness, `--use-angle=gles`

- Home, library, Quick Access, the on-screen keyboard, the Media page and video render correctly. Chromium reports
  `ANGLE_OPENGLES` with GPU compositing and GPU raster on.
- 640x360 video in the page: 19.4 frames shown per s (16.5-16.7 with the default flags, table above).
- Home screen D-pad without the samplers: 12.9 frames per s.
- Killing the web helper's GPU process: Chromium started a new one on ANGLE OpenGL ES; D-pad 11.9 frames per s.
- Sleep on the home screen and wake with the power key: the UI draws normally; D-pad 12.5 frames per s.
- No kernel GPU messages other than Panfrost's memory shrinker, which also appears with the default flags. No core
  dumps, no service restarts, no failed units.
- With `CEF_GPU=0` the flag makes the GPU process crash twice at start; Chromium then uses SwiftShader as before
  (home screen 5.6 frames per s with the samplers). `session.conf` says to clear it in that case.
