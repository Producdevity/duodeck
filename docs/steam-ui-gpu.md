# Steam UI on the GPU

**Decision: keep `CEF_GPU=1` (the default).** Steam's web UI (steamwebhelper) draws on the GPU through Panfrost.
`CEF_GPU=0` in `/etc/duodeck/session.conf` switches it back to software rendering (SwiftShader); restart
`steam-session.service` after changing it.

GPU rendering gives the full-screen UI 1.7 to 2.2 times the frames and video 2.4 times. Games run the same, memory use
is the same or lower, and start-up takes as long. With software rendering, Quick Access over a game blacks out the
rest of the screen. One cost remains: moving through Quick Access itself is about a third less smooth with the GPU.

**Decision: run the web helper with `--use-angle=gles`** (`WEBHELPER_EXTRA_ARGS` in `session.conf`). Chromium then
draws through OpenGL ES instead of desktop OpenGL. The home screen gains about 8 % frames, the library and Quick
Access on the home screen about 6 %. Over a game the change stays inside the spread. No other switch tested beat
the spread on more than one screen. See [Web helper flags](#web-helper-flags).

**Decision: lighter effects in Steam's own windows (`STEAM_UI_LIGHT_EFFECTS=1`, the default).** Long decorative
animations stop, and background blurs become more opaque panels. Moving through the home screen draws 24-26 frames
per s instead of 14-16, the library 30-32 instead of 9-10. After a move on the home screen, Steam no longer draws
about 20 frames per s for the next 50 s. See [Light effects](#light-effects).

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
  Since gamescope 1.11 colour management stays off and Night mode uses the display's gamma table; Quick Access
  over Balatro with Night mode on then runs at 33.4 fps instead of 20.1 (packages/gamescope/README.md).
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
  (home screen 5.6 frames per s with the samplers). `duodeck-steam` therefore leaves out `--use-angle=*` when
  `CEF_GPU` is not 1.

## Light effects

### Why the idle home screen draws 20 frames per s

Two CSS animations in Steam's home screen, not any process, keep the UI drawing:

- The hero art behind the selected game zooms slowly: 25 s, played forward and back, so 50 s per move.
- The focus outline pulses: 1.2 s, 20 times.

Each D-pad move starts both again. Idle on the home screen after one press: 21-22.6 frames per s and 61 % CPU of all
four cores, for about 50 s. With the animations stopped: 27 frames in 30 s and 9 % CPU.

### What else was tried

Each lever was measured in the same Steam session, alternating with stock, two or three rounds (UI scale 0.685,
Steam's styles changed at run time over DevTools). Frames on screen per s.

| Change | Home, D-pad | Library | Quick Access on home |
| --- | --- | --- | --- |
| Stock | 11.4-12.0 | 10.1-10.3 | 19.7-21.3 |
| Long animations stopped | 12.0 | 7.1-9.8 | 32.2-32.5 |
| Long animations stopped, blurs replaced by panels (shipped) | 22.8-23.3 | 29.4-32.2 | 31.6-34.8 |
| Same, plus `blur()` removed from filters | 22.0-23.8 | 32.8-36.7 | 31.4-33.7 |
| Same, plus blend modes set to normal | 23.6-24.3 | 32.7-33.7 | 30.9-33.6 |
| GPU clock fixed at 800 MHz | 10.8-12.2 | 9.1-9.4 | 20.3-21.6 |

- Background blurs (`backdrop-filter`) are the large cost while moving: each one is an extra render pass over the
  area behind it. The animations are the idle cost, and behind Quick Access.
- Taking `blur()` out of filters and blend modes adds nothing beyond the spread, and changes more of the look. They are
  not shipped.
- The GPU clock is not the limit: fixed at its maximum it gives the same frames. With the shipped effects, Quick
  Access on the home screen runs the GPU at about 370 MHz instead of about 570.
- The UI already renders at the panel's 640x480. Panfrost's buffer object shrinker runs rarely. The 6-7 ms the
  GPU process waits on X for vsync parameters per frame can be turned off with ANGLE features, with no measured
  gain (Navigation speed below).
- Steam's own Reduce Motion setting (or its low-performance mode) sets Steam's `LowPerfMode` class. In Steam's CSS
  that stops the hero zoom and turns off only 2 of the 12 background blurs. Setting it in `localconfig.vdf` while
  Steam was stopped did not take effect; Steam kept its own value.

### How it works

Steam's files cannot be edited: its checksum pass reinstalls the client. `steam-shims/taskset` is already first on
`PATH` for the web helper start. With `STEAM_UI_LIGHT_EFFECTS=1` it:

1. makes two FIFOs in a private directory under `$XDG_RUNTIME_DIR` and opens them read-write as fds 3 and 4, so
   opening them never blocks;
2. starts `/usr/lib/duodeck/steam-effects anim,backdrop,roothas,rvscroll,navpin,phfocus,blurfade,heroshade <dir>`
   (options under Navigation speed and Frame rate and the press path below), which opens the FIFOs and removes the
   directory;
3. starts the web helper with Chromium's `--remote-debugging-pipe` (DevTools over fds 3 and 4, no port) and
   `LD_PRELOAD=/usr/lib/duodeck/steam-devtools-pipe.so`.

With or without light effects, the web helper gets Steam's own `--enable-features` list with
`AllowUndamagedNonrootRenderPassToSkip` appended (Chromium keeps only the last `--enable-features`).

steamwebhelper closes every inherited fd above 2 when it starts. The preload library
(`rootfs/src/steam-devtools-pipe.c`) keeps 3 and 4 open in the browser process only, when its command line has
`--remote-debugging-pipe` and both fds are pipes. It removes itself from `LD_PRELOAD`, so Chromium's child processes
and games do not load it. A bash coproc
cannot carry the pipe: bash marks its fds close-on-exec, and copies keep that flag.

`steam-effects` attaches to each Steam UI window (`about:blank` page targets, never web pages) and adds one style
element built from the window's own stylesheets, so it follows Steam's renamed classes:

- `anim`: animations that run 10 s or longer in total get `animation: none` (or are paused in a list of animations).
- `backdrop`: `backdrop-filter: none`. A translucent background colour behind it becomes more opaque
  (alpha a becomes 1 - (1 - a) x 0.4, at most 0.95); a panel with only a darkening blur gets a dark background.

The style is rebuilt when Steam adds stylesheets. `steam-effects` keeps reading the pipe until the browser exits, so
the browser never blocks on it.

`steam-effects` also relays the pipe for root, so tools on the device need no DevTools port: a Unix socket at
`$XDG_RUNTIME_DIR/steam-devtools.sock` takes connections from uid 0 only and refuses every other user, `steam` (games
and ports) included. Each message is DevTools JSON followed by a NUL byte, as on the pipe. A client reaches a window
with `Target.attachToTarget` (always flattened) and its `sessionId`; replies and events go only to the client that
asked, and its sessions are detached when it disconnects. `Target.setDiscoverTargets` from a client only chooses
whether it gets `Target` events, as the browser's setting is shared with `steam-effects`.

`STEAM_UI_LIGHT_EFFECTS=0` in `/etc/duodeck/session.conf` turns it off; restart `steam-session.service`.

### Results

The shipped files against `STEAM_UI_LIGHT_EFFECTS=0`, three rounds of alternating fresh Steam sessions (2026-11-29,
`CEF_GPU=1`, `--use-angle=gles`). Each window is 15-30 s; one number per round.

| | `STEAM_UI_LIGHT_EFFECTS=0` | `1` (shipped) |
| --- | --- | --- |
| Home, D-pad left and right: frames on screen per s | 15.5, 14.4, 15.5 | 23.9, 24.3, 25.7 |
| Library, scrolling down and up: frames on screen per s | 9.7, 9.3, 9.9 | 31.8, 29.9, 31.1 |
| Quick Access on home, D-pad up and down: frames per s | 20.1, 20.4, 20.2 | 27.2, 27.3, 28.8 |
| Home, 30 s after one D-pad press: frames drawn | 837, 858, 854 | 34, 30, 27 |
| Same: CPU, all 4 cores | 72 %, 72 %, 72 % | 16 %, 16 %, 21 % |
| Same: GPU clock, mean | 497-528 MHz | 208-228 MHz |
| Same: GPU temperature | 58.9-60.0 °C | 48.9-50.6 °C |

On the home screen and in the library CPU use is 83-86 % of all cores in both, so the same CPU time gives more
frames. Quick Access takes less with the shipped files: 69-71 % against 79-80 %.

### Robustness

One session with the shipped files, UI scale 0.8:

- The style is in all four Steam windows (Big Picture, Quick Access, main menu, notifications) after start-up, after
  Quick Access and the main menu open, over Balatro and back home.
- The preload is mapped only by the web helper's browser process (checked in `/proc/*/maps`), also with Balatro
  running. No FIFO directory is left behind.
- Balatro starts (44 s to its process), Quick Access opens over it, and it closes back to the home screen.
- Reloading Steam's UI: the new windows get the style. Killing the GPU process: the style stays and the UI draws.
- Killing `steam-effects`: the browser keeps running and the windows keep their style; windows opened later stay
  stock until the next web helper start. Killing the browser: Steam starts a new web helper, which gets a new pipe
  and `steam-effects`.
- DevTools port off (`CDP_PORT=` empty): no port listens, and the home screen draws 28 frames in 30 s after a press.
- `CEF_GPU=0`: works the same.
- Steam start, sign-in, the home screen, library, Quick Access and the main menu render correctly; screenshots show
  blurred panels as darker solid panels.

## Navigation speed

Moving between game cards on the home screen took about 0.6 s from press to the new focus on screen, and a held D-pad
moved 2 cards per s. More `steam-effects` options address the causes. Only options that cut work are on by default.
`snapscroll`, `focusfirst` and `focusecho` were removed from the default on 2026-11-30. They made a press look answered
sooner by skipping the scroll animation or reordering the render, without drawing frames any faster. The results
below were measured with them on.

### Causes

Found with Chrome traces of single D-pad presses and of Quick Access opening (style invalidation tracking on).

| Cause | Cost | Option |
| --- | --- | --- |
| The home carousel moves focus only when its 120 ms scroll animation ends; slow frames stretch it to 170-280 ms | press to focus event 170-250 ms | `snapscroll` (off: skips the scroll animation) |
| react-virtualized sets `pointer-events: none` on the list while it scrolls and back 150 ms later; each change restyles every card | about 250 elements, twice per move | `rvscroll` |
| The focus glow behind capsules is a blurred layer scaled about 20 times; its .4 s fade redraws it every frame | 60-70 ms GPU per focus frame | `blurfade` |
| Steam starts in mouse mode; the first D-pad press (and any press after touch or mouse input) adds `Focusable` to about 180 panels | about 960 elements, close to 1 s | `navpin` |
| A `::placeholder` rule under `.gpfocuswithin` makes Chromium restyle the whole subtree of each element that gains or loses that class | about 930 elements, 150-310 ms, on each Quick Access open and close | `phfocus` |
| `:root:has()` rules are re-checked on the root for DOM changes | smaller | `roothas` |

- `snapscroll` and `navpin` run in Steam's SharedJSContext. `snapscroll` makes Steam's property animation end in the
  same call for scroll animations of react-virtualized lists only; End() sets the final position and runs the
  completion, as when the animation runs out. `navpin` keeps the focus mode on the controller and sets it at start.
- `phfocus` drops the `.gpfocuswithin` entry only when the same rule also has the `:focus-within` entry. Steam's
  controller focus moves DOM focus too, so the placeholder looks the same.
- `blurfade`: the glow appears and goes without the .4 s fade.

### Results

Shipped options against `anim,backdrop` (the previous default), three rounds of alternating fresh sessions
(2026-11-30, `CEF_GPU=1`, `--use-angle=gles`). Press times are medians of 6 single presses on the home screen, from
the press to the web helper presenting the frame.

| | `anim,backdrop` | Shipped |
| --- | --- | --- |
| Press to focus event (ms) | 208, 242, 253 | 16, 16, 17 |
| Press to new focus presented (ms) | 558, 576, 608 | 275, 283, 277 |
| GPU time of that frame (ms) | 165, 154, 148 | 94, 94, 94 |
| Cards moved in 3 s of held D-pad right | 7, 6; 7, 6; 5, 6 | 11, 11; 11, 11; 10, 12 |
| Quick Access open, first frame (ms) | 1180, 1153, 1184 | 998, 1052, 992 |
| Quick Access open, settled (ms) | 1376, 1335, 1362 | 1146, 1214, 1122 |
| Quick Access close, settled (ms) | 967, 949, 921 | 876, 745, 797 |
| Home, D-pad left and right: frames per s | 27.3, 26.8, 25.2 | 25.7, 27.0, 26.3 |
| Library, scrolling: frames per s | 36.3, 36.8, 38.7 | 36.3, 34.6, 36.2 |

- The largest style recalculation on Quick Access open and close drops from 933 and 937 elements to 211.
- Frames per s stay the same. Most of the press-time gain came from `snapscroll`, which draws fewer, larger steps
  instead of faster frames.
- Stock Steam shows the first frame of its scroll slide 90-160 ms after a press, before focus moves. With
  `snapscroll` the first change came at about 280 ms.

Tried and not shipped (same method):

- `--disable-gpu-rasterization` (with and without 3 raster threads): press to present 517-577 ms against 485-526,
  first change 202-243 ms against 95-102. Slower.
- ANGLE features `disableSyncControlSupport,disableTimestampQueries` (no X round trips for vsync per frame): 499 and
  546 ms against 485 and 526. No gain.
- Stopping the focus ring's outline animation, the capsule shine and the shadow transition: within noise each;
  only the glow fade (`blurfade`) is a clear gain.
- Polling the Quick Access key every 16 ms instead of 60 (ADC key, `60-duodeck-stick-poll.rules`) is shipped: it
  takes 30 ms off that key on average and 44 at worst.


### First frame after a press

**Decision: `focusfirst` and `focusecho` are off.** With them, the frame that shows the new focus comes 50-60 ms
sooner on the home screen and about 40 ms sooner in the library. The hero art and game details then follow a frame
or more later. The total work and the frame rate are unchanged.

Without them, Steam handles a D-pad press in one synchronous React render: the focus classes, the hero art, the game
details and every store that watches focus. The frame with the new focus waits for all of it.

- `focusfirst` runs the first press of a move inside React's `startTransition`. The focus classes come from
  `useSyncExternalStore`, which React always renders at once; the hero art and game details become a transition that
  React renders after the frame. Repeats of a held press stay synchronous: as transitions, a held D-pad moved 4-5
  cards in 3 s instead of 8-12.
- `focusecho` gives the new element Steam's `gpfocus` class at once and holds the store notifications of the move
  until the window has drawn its next frame. React then renders as before and sets the same classes.
- Alone, `focusecho` changes nothing (279-307 ms against 281-301): React renders the held updates in the same task.

Median press to new focus presented over 6 single presses, one number per fresh session (2026-11-30, the shipped
options before against the shipped options with these two):

| | Before | `focusfirst,focusecho` |
| --- | --- | --- |
| Home, press to new focus presented (ms) | 281, 282, 291, 292, 298, 301 | 201, 219, 220, 229, 229, 236, 239, 244 |
| Library (All Games), same (ms) | 159, 178 | 123, 129 |
| Home, cards moved in 3 s of held D-pad right | 8-12 | 8-11 |

### Where the rest goes

Chrome traces of the home screen with both options, median of the frame that shows the new focus (about 230 ms):

| Step | ms | What |
| --- | --- | --- |
| Input task | about 60 | `focus()` restyles 8 elements (7.5 ms); Steam's focus tree reads the new element's rect at once (`getBoundingClientRect`, 18 ms of style and 2 ms of layout); React renders the focus classes (12-15 ms) |
| Main frame | about 40 | the carousel's scroll event forces another style pass inside react-virtualized (10 ms); paint, layerize and commit 15 ms |
| GPU process draw | 50-75 | raster of 17-19 tiles 25-55 ms, of which the carousel's own layer 8-29 ms; filter, mask and blend passes 14-20 ms |
| Swap to on screen | 10-20 | the next vsync |

- Style costs about 0.5 ms per element on this CPU. Moving the rect read into the next frame (`lazyrect`, tested,
  not kept) moves the same style work there: 222-234 ms against 219-244.
- The carousel's own layer (`ReactVirtualized__Grid`, 640x220) is repainted whole on every move; the trace does not
  say why. The focused capsule's shine and ring animations repaint its layer every frame for about 1 s after a move.

### Tried and not kept (round 3)

Same method, against the shipped options with `focusfirst,focusecho` in the same job:

| Option | Press to present (ms) | Result |
| --- | --- | --- |
| `focusfx` (no shine sweep, instant ring, brightness and shadow) | 198, 207, 208, 209 against 229-239; library 120, 120 against 123, 129 | Faster on the home screen; changes the look, so off by default until that is decided |
| `focusquiet` (the transitions part of `focusfx`) | 212, 227 | Inside the spread alone |
| `focusstill` (the animations part of `focusfx`) | 215, 228 | Inside the spread alone |
| `focusfirst` on every press, repeats included | 222, 225 | Held D-pad moved 4-5 cards in 3 s instead of 8-12 |
| `lazyrect` (focus rect read in the next frame) | 234, 222 | Inside the spread |
| `focushold` (transitions wait 120 ms) | 218, 234 | Inside the spread |
| `heroflat` (no brightness filter on the hero art, a diagnostic) | 213, 213 against 201, 220 | Inside the spread: the hero art's filter pass is not what costs |
| `herodim` (the hero art's brightness filter on its masked container, same look) | 220, 222 against 201, 220 | Inside the spread |
| `cardlayer` (every home capsule its own layer) | 313, 316 against 261, 288 | Slower |
| `glowlite` (glow without blur) with `cardlayer` | 317, 357 | Slower |
| `--disable-gpu-vsync` | 219, 228 | Inside the spread |
| `--gpu-rasterization-msaa-sample-count=0` | 235, 236 | Inside the spread |
| `mqfreeze` (Quick Access media queries fixed at the shown size) | Quick Access open 990-1128 against 982-1046 | No gain: the window keeps its shown size after the first open |

## Frame rate and the press path (round 4)

**Decision: `AllowUndamagedNonrootRenderPassToSkip` and `heroshade` are on.** Both draw the same pixels with less
GPU work. Press latency did not move: it is set by work on Steam's page thread, measured hop by hop below.

| Option | Look | What |
| --- | --- | --- |
| `AllowUndamagedNonrootRenderPassToSkip` (web helper feature) | Same look, less work | The compositor reuses filter, mask and blend passes whose content did not change |
| `heroshade` | Same look, less work | The hero art's `brightness(50%)` filter becomes a 50 % black layer; pixel check max difference 2 of 255, mean 0.06 |

Fresh sessions, one round each (2026-11-30, `CEF_GPU=1`, `--use-angle=gles`). Frame rate from gamescope; CPU ms per
frame from Chrome traces of the same windows (all web helper threads).

| | Before | Feature only | Feature, `heroshade` and ANGLE sync features |
| --- | --- | --- | --- |
| Home, held D-pad: frames per s | 21.5; 18.3 | 28.6 | 28.2 |
| Home, presses 3 per s: frames per s | 24.9; 23.0 | 27.7 | 29.0 |
| Library, held D-pad: frames per s | 22.2; 19.7 | 26.2 | 21.3 |
| Home, held: CPU ms per frame | 27.4 | | 18.0 |
| Home, presses: CPU ms per frame | 23.2 | | 16.8 |
| Non-root render passes per frame | 5.6 | | 4.4 |
| Press to new focus presented (ms) | 436; 406 | 431 | 414 |

- Two rounds of "Before", one per pair. The ANGLE features (`disableSyncControlSupport,disableTimestampQueries`) gave
  no gain in round 3 and are not shipped.
- `heroshade`'s own frame-rate gain is not separable from the feature's at this noise level; it removes the hero
  art's render pass.

### The press path

One single press, from the key edge to the frame on screen. Key edges are written into `gpio-keys-control`, ahead of
InputPlumber; a reader on Steam's virtual controller (hidraw) times InputPlumber's report; a Chrome trace times the
page side on the same clock. Median of 6 presses on the home screen, shipped options.

| Hop | At (ms) | Step (ms) | What |
| --- | --- | --- | --- |
| InputPlumber's controller report | 0.6 | 0.6 | |
| Steam client, web helper, page (`HandleControllerInputMessages`) | 3.3 | 2.7 | |
| Steam's direction event | 5.1 | 1.8 | |
| Focus moves (`focusin`) | 166 | 161 | Steam's carousel scroll animation runs first; focus moves when it ends |
| Commit of the frame with the new focus | 325 | 159 | One page task: React render 100-130 ms, style 32-49 ms, paint 13-17 ms |
| Presented | 428 | 103 | Raster, GPU draw, swap |

- Input, InputPlumber and the IPC to the page take about 5 ms together.
- The scroll animation before focus is Steam's design (`snapscroll` cut it and was removed as a motion change).
- The page task is CPU-bound: thread time is 85-95 % of its wall time, with the CPU at 1.99 GHz (performance
  governor).
- For 1.2 s after a press the page's main thread is 80 % busy: script 340-390 ms, style 156-164 ms, paint and
  layerize 230-260 ms. Layerize alone is 6-12 ms in most frames.

### Late release on a held D-pad

Releasing a held D-pad reaches the controller report in 0.8 ms but the page 149-628 ms later (median 242, 6 holds).
In each case the page's main thread was 95-100 % busy in that window with 180-300 ms frames, the re-render of each
repeat. Steam's held-direction repeat is a timer in the page, so one more repeat fires before the release is read:
every hold moved one card too far. Rarer: in 2 of about 40 traces the browser's IO thread was off CPU for 1.3-3.3 s
(wall time far above thread time), which delays the release by that much.

### `shinefx` (opt-in, not on by default)

Same look (edge AA differs by ≤11 on 1-2 px columns, within stock-vs-stock edge noise). The shine sweep over a focused
home capsule moves a wider copy of its gradient with a transform instead of animating `background-position`; Steam's
duration, easing, opacity and sweep positions are kept (the tile moves 3.6 capsule widths in both). Frozen at seven
times of the sweep, the capsule art differs from stock by at most 2 of 255.

It is off because every single press gets slower while only a held D-pad gets faster. Two pairs, fresh sessions:

| | Home held: frames per s (p95 ms) | Home presses: frames per s | Library held: frames per s | Press to present (ms) | Commit to present (ms) |
| --- | --- | --- | --- | --- | --- |
| Pair 1, stock | 24.1 (133) | 31.6 | 13.2 | 411 | 85 |
| Pair 1, `shinefx` | 29.9 (83) | 26.4 | 26.9 | 447 | 100 |
| Pair 2, stock | 30.2 (83) | 32.7 | 26.2 | 422 | 94 |
| Pair 2, `shinefx` | 37.8 (50) | 32.1 | 30.1 | 451 | 101 |

Likely cause of the slower press, not proven: the sweep's `::after` becomes its own compositor layer, five capsule
widths wide, which is rasterised on the first frame of every focus change.

### Tried and not kept (round 4)

| Option | Result |
| --- | --- |
| `capnofilter` (focused capsule without `filter: brightness(1)`) | Changes the look: the capsule art is about 11 % softer (edge energy 22.5 against 25.4) |
| `glowbake` (focus glow filtered once on a canvas) | Changes the look: the glow is darker, max 20 of 255 |
| Mesa 26.3.1 (separate build) | Inside the spread: home held 27.0 against 22.7 frames per s, presses 24.6 against 25.0, library 17.7 against 19.5 |
| Mesa main (27.0-devel) | Slower: home held 18.4 against 26.1 frames per s, presses 12.3 against 27.6 |
| `--js-flags=--no-lazy-feedback-allocation` | Slower: script after a press 460 ms against 344, press to present 466 ms against 411 |
| Page thread alone on CPU 3, the rest of Steam on CPUs 0-2 | Slower: home held 19.1 against 30.4 frames per s, press to present 533 ms against 499; the page thread still waited 27 % of its run time |
| The same for the Steam client and web helper only (gamescope, Xwayland and games on all cores) | Slower: home held 23.4 against 30.8 frames per s, press to present 434 ms against 409 |

Steam's page thread waits on the run queue for about a fifth of its run time (21 % over 46 s of presses and holds),
but the page task after a press is not what waits: its wall time is within 10-17 ms of its thread time with or without
a core to itself. The cost is the task's own work.

The GPU process main thread has no hot spot: ANGLE and Chromium 49 %, Mesa 28 %, kernel 20 %.
