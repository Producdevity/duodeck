# Steam UI on the GPU

Three settings in `/etc/duodeck/session.conf` decide how Steam's web UI (`steamwebhelper`) draws. Restart
`steam-session.service` after changing any of them.

| Setting | Default | Effect |
| --- | --- | --- |
| `CEF_GPU` | `1` | The UI draws on the GPU through Panfrost. `0` switches back to software rendering (SwiftShader) |
| `WEBHELPER_EXTRA_ARGS` | `--use-angle=gles` | Chromium draws through OpenGL ES instead of desktop OpenGL: about 8 % more frames on the home screen, about 6 % in the library and Quick Access on the home screen. Over a game no change. `duodeck-steam` drops `--use-angle=*` when `CEF_GPU` is not 1 |
| `STEAM_UI_LIGHT_EFFECTS` | `1` | Long decorative animations stop and background blurs become more opaque panels. Moving through the home screen draws 24-26 frames per s instead of 14-16, the library 30-32 instead of 9-10. After a move on the home screen Steam no longer draws about 20 frames per s for the next 50 s ([Light effects](#light-effects)) |

Tested on the RG DS with Mesa 26.3.1, gamescope 3.17.0 and the Steam client beta of 2026-11-27, signed in.

## GPU rendering

GPU rendering gives the full-screen UI 1.7 to 2.2 times the frames and video 2.4 times. Games run the same, memory use is
the same or lower, and start-up takes as long. With software rendering, Quick Access over a game blacks out the rest of
the screen. Frames on screen per s, GPU off against on:

| | GPU off | GPU on |
| --- | --- | --- |
| Home, D-pad left and right | 6.1-6.4 | 13.0-14.3 |
| Library, scrolling | 5.2-5.3 | 9.0 |
| 640x360 video in the UI | 6.6-7.0 | 16.5-16.7 |
| UI idle: CPU, all 4 cores | 13-14 % | 13-14 % |
| UI idle: memory of all user processes (PSS) | 1272-1277 MB | 1212-1217 MB |
| UI idle: GPU clock | 800 MHz | 300 MHz |
| Balatro main menu with Steam behind it, game fps | 34.5 | 34.2-34.4 |
| Quick Access open over Balatro, game fps | 28.4-28.6 | 28.4-28.5 |
| Cold session start to home screen | 50.0-50.5 s | 46.5-47.8 s |

- With a game in front, Steam's UI does no GPU work in either mode.
- With the GPU off, Quick Access over a game leaves the screen left of the menu black. With the GPU on the game shows
  there.
- Night mode turns on and off from Quick Access in both modes. Since gamescope 1.11 colour management stays off and Night
  mode uses the display's gamma table; Quick Access over Balatro with Night mode on then runs at 33.4 fps instead of
  20.1 ([packages/gamescope/README.md](../packages/gamescope/README.md)).
- The GPU mode survives killing the web helper's GPU process (Chromium starts a new one on the GPU), repeated session
  restarts and sleep.

Known cost: moving through Quick Access draws about 30 % fewer frames with the GPU (home screen 33.4 against 40.7-41.8;
over Balatro 10.9-12.7 against 12.4-22.1) and uses about 9 points more CPU on the home screen. Xwayland's GPU time rises
from 3 % to 14 % at the same time. The cause was not investigated. The game's own frame rate does not change.

Why there is no per-game switch: the flags are read when `steamwebhelper` starts, and Chromium falls back to software
only after its GPU process crashes, and only one way. Switching with a game focused would mean restarting Steam's UI
under the game (about 45 s) and would bring back the black area beside Quick Access.

### SteamOS client mode (`STEAMOS=1`)

Client mode (`-steamos3 -steampal -steamdeck`) gives Quick Access > Performance its overlay level slider and the power
menu. It costs about 2 of 16 frames per s on the home screen: `-steamos3` or `-steamdeck` alone costs about 2 frames per s
(the web helper's main thread does more work per frame), `-steampal` alone is free but leaves Quick Access > Performance
with only an FPS counter. The hidden performance overlay (mangoapp), GPU profiling (`profiling=1`), UI scale 0.685
against 0.548 and the black start-up movie cost nothing measurable.

## Web helper flags

Frames on screen per s from gamescope's frame timing, GPU on, a fresh Steam session per run. "QAM" is Quick Access.

| Flags | Home | Library | QAM on home | QAM over Balatro: game fps / menu frames |
| --- | --- | --- | --- | --- |
| None (desktop OpenGL) | 10.2-11.1, mean 10.6 | 9.1-9.6 | 18.0-19.3 | 21.7-22.9 / 8.9-9.6 |
| `--use-angle=gles` (default) | 11.0-11.9, mean 11.4 | 9.4-10.7 | 19.2-20.7 | 22.5-22.9 / 8.9-10.7 |
| `--use-gl=egl` | 5.8 | 5.0 | 7.4 | Chromium falls back to software |
| `--disable-frame-rate-limit` | 8.9 | 6.7 | 13.5 | CPU 93 %; worse |
| `--use-angle=gles --disable-gpu-rasterization` | 11.5-13.3, mean 12.1 | 9.5-10.1 | 20.0-20.9 | 22.4 / 11.1-11.5 |

ANGLE on OpenGL ES is the only change that beat the spread on the home screen, and it is not worse anywhere. Inside the
spread: `mesa_glthread=true`, `--disable-gpu-vsync`, `--disable-smooth-scrolling`, `--num-raster-threads=3`,
`--enable-zero-copy`, running the web helper at nice -5 and Steam's Reduce Motion setting. CPU raster
(`--disable-gpu-rasterization`) on top of ANGLE gives about 10 % more menu frames for Quick Access on the home screen
only, and it made video slower in one run (18.8 against 19.4 frames per s), so it is not shipped. With `CEF_GPU=0` the
`--use-angle` flag makes the GPU process crash twice at start before Chromium uses SwiftShader.

Where the frame time goes (home screen, D-pad, default flags, the four cores 83-85 % busy):

- The web helper's GPU process main thread is busy 97 % of the time. Each frame draws about 12 render passes at about
  3 ms each, waits 6-7 ms for vsync parameters from X and flushes tile raster. About 35 % of it is kernel time (Panfrost
  job submission and buffer object create, map and unmap), 27 % Mesa, 16 % Skia and 7 % ANGLE.
- The page's main thread is busy 74 % (98 % in the library). One main frame takes about 67 ms, of which 42 ms is style
  recalculation that Steam's scripts force inside animation-frame callbacks.
- The render passes come from Steam's CSS: 12 backdrop blurs (two of 8 px over large areas, ten of 100 px), 13 elements with
  blur, saturate and brightness filters, 11 multiply blends, 3 masks and 44 opacity groups on the home page. Command-line
  switches cannot change that; [Light effects](#light-effects) does.
- Quick Access over a game: the game drops from 34 to about 28 fps with the menu open and still and to about 22 fps while
  moving through it. gamescope composites the menu on the GPU because the display has one plane that can take the menu's
  AFBC buffer (see `packages/gamescope/README.md`).

## Light effects

### Why the idle home screen draws 20 frames per s

Two CSS animations in Steam's home screen keep the UI drawing, not any process. The hero art behind the selected game
zooms slowly (25 s, forward and back, so 50 s per move) and the focus outline pulses (1.2 s, 20 times). Each D-pad move
starts both again. Idle on the home screen after one press: 21-22.6 frames per s and 61 % CPU of all four cores for about
50 s. With the animations stopped: 27 frames in 30 s and 9 % CPU.

Background blurs (`backdrop-filter`) are the large cost while moving, because each is an extra render pass over the area
behind it; the animations are the idle cost and the cost behind Quick Access. Taking `blur()` out of filters or setting
blend modes to normal added nothing beyond the spread and changes more of the look, so they are not shipped. The GPU
clock is not the limit (fixed at 800 MHz the frames are the same); with the shipped effects Quick Access on the home
screen runs the GPU at about 370 MHz instead of about 570. Steam's own Reduce Motion setting only stops the hero zoom and
2 of the 12 blurs, and could not be set from `localconfig.vdf`.

### How it works

Steam's files cannot be edited: its checksum pass reinstalls the client. `steam-shims/taskset` is already first on `PATH`
for the web helper start. With `STEAM_UI_LIGHT_EFFECTS=1` it:

1. makes two FIFOs in a private directory under `$XDG_RUNTIME_DIR` and opens them read-write as fds 3 and 4, so opening
   them never blocks;
2. starts `/usr/lib/duodeck/steam-effects anim,backdrop,roothas,rvscroll,navpin,phfocus,blurfade,heroshade,barclip <dir>`, which
   opens the FIFOs and removes the directory;
3. starts the web helper with Chromium's `--remote-debugging-pipe` (DevTools over fds 3 and 4, no port) and
   `LD_PRELOAD=/usr/lib/duodeck/steam-devtools-pipe.so`.

With or without light effects, the web helper gets Steam's own `--enable-features` list with
`AllowUndamagedNonrootRenderPassToSkip` appended (Chromium keeps only the last `--enable-features`). The compositor then
reuses filter, mask and blend passes whose content did not change.

`steamwebhelper` closes every inherited fd above 2 when it starts. The preload library (`rootfs/src/steam-devtools-pipe.c`)
keeps 3 and 4 open in the browser process only, when its command line has `--remote-debugging-pipe` and both fds are
pipes. It removes itself from `LD_PRELOAD`, so Chromium's child processes and games do not load it. A bash coproc cannot
carry the pipe: bash marks its fds close-on-exec.

`steam-effects` attaches to each Steam UI window (`about:blank` page targets, never web pages) and adds one style element
built from the window's own stylesheets, so it follows Steam's renamed classes. The style is rebuilt when Steam adds
stylesheets. The options are listed in the script's header; the default set is:

| Option | What it does |
| --- | --- |
| `anim` | Animations that run 10 s or longer in total get `animation: none` |
| `backdrop` | `backdrop-filter: none`; a translucent background behind it becomes more opaque (alpha a becomes 1 - (1 - a) x 0.4, at most 0.95), a panel with only a darkening blur gets a dark background |
| `rvscroll` | react-virtualized lists keep `pointer-events` while they scroll. Toggling it restyled about 250 elements, twice per move |
| `navpin` | Steam's focus mode stays on the controller after mouse, touch or trackpad input. The first D-pad press after those added `Focusable` to about 180 panels (about 960 elements, close to 1 s) |
| `phfocus` | Drops the `.gpfocuswithin` entry of a `::placeholder` rule that also has `:focus-within`. It made Chromium restyle about 930 elements (150-310 ms) on each Quick Access open and close |
| `roothas` | `:root:has()` rules are matched through an attribute on the root, so DOM changes do not recheck them |
| `blurfade` | The blurred focus glow behind capsules appears and goes without its .4 s fade, which redrew a layer scaled about 20 times every frame (60-70 ms GPU per focus frame) |
| `heroshade` | The hero art's `brightness(50%)` filter becomes a 50 % black layer. Same look (max difference 2 of 255), one render pass less |
| `barclip` | On a game's page, content scrolled under the 40 px status bar is clipped at the bar. The page stops scrolling when the sticky tabs reach the top, which left the Steam Cloud line behind the clock and icons. CSS scroll-driven animation: no script and no work at rest |

`steam-effects` keeps reading the pipe until the browser exits, so the browser never blocks on it. If `steam-effects`
dies, the browser keeps running and open windows keep their style; windows opened later stay stock until the next web
helper start. If the browser dies, Steam starts a new web helper, which gets a new pipe and `steam-effects`. It works with
`CEF_GPU=0` and with the DevTools port off (`CDP_PORT=` empty).

`steam-effects` also relays the pipe for root, so tools on the device need no DevTools port: a Unix socket at
`$XDG_RUNTIME_DIR/steam-devtools.sock` takes connections from uid 0 only and refuses every other user, `steam` (games and
ports) included. Each message is DevTools JSON followed by a NUL byte, as on the pipe. A client reaches a window with
`Target.attachToTarget` (always flattened) and its `sessionId`; replies and events go only to the client that asked, and
its sessions are detached when it disconnects. `Target.setDiscoverTargets` from a client only chooses whether it gets
`Target` events, as the browser's setting is shared with `steam-effects`.

`STEAM_UI_LIGHT_EFFECTS=0` turns it all off.

### Results

The shipped files against `STEAM_UI_LIGHT_EFFECTS=0` (`CEF_GPU=1`, `--use-angle=gles`, three rounds of alternating fresh
sessions):

| | `STEAM_UI_LIGHT_EFFECTS=0` | `1` (default) |
| --- | --- | --- |
| Home, D-pad left and right: frames on screen per s | 14.4-15.5 | 23.9-25.7 |
| Library, scrolling: frames on screen per s | 9.3-9.9 | 29.9-31.8 |
| Quick Access on home, D-pad up and down: frames per s | 20.1-20.4 | 27.2-28.8 |
| Home, 30 s after one D-pad press: frames drawn | 837-858 | 27-34 |
| Same: CPU, all 4 cores | 72 % | 16-21 % |
| Same: GPU clock, mean | 497-528 MHz | 208-228 MHz |
| Same: GPU temperature | 58.9-60.0 °C | 48.9-50.6 °C |

On the home screen and in the library CPU use is 83-86 % of all cores in both, so the same CPU time gives more frames.
Quick Access takes less with the shipped files (69-71 % against 79-80 %). Blurred panels show as darker solid panels.

## Navigation speed

Moving between game cards on the home screen took about 0.6 s from press to the new focus on screen, and a held D-pad
moved 2 cards per s. The `steam-effects` options above that cut work (`rvscroll`, `navpin`, `phfocus`, `blurfade`,
`roothas`) address the causes. Against `anim,backdrop` alone:

| | `anim,backdrop` | Default set |
| --- | --- | --- |
| Quick Access open, settled | 1335-1376 ms | 1122-1214 ms |
| Quick Access close, settled | 921-967 ms | 745-876 ms |
| Largest style recalculation on Quick Access open and close | 933 and 937 elements | 211 |
| Home, D-pad left and right: frames per s | 25.2-27.3 | 25.7-27.0 |
| Library, scrolling: frames per s | 36.3-38.7 | 34.6-36.3 |

Frames per s stay the same. Press latency is set by work on Steam's page thread (below). An earlier option, `snapscroll`
(the scroll animation ends at once), cut press to new focus presented from 558-608 ms to 275-283 ms, but it only drew
fewer, larger steps, and it was removed as a motion change. The current press to presented frame is about 430 ms.

With `AllowUndamagedNonrootRenderPassToSkip` and `heroshade` the home screen with a held D-pad went from 18.3-21.5 to
28.2 frames per s, and CPU per frame from 27.4 to 18.0 ms; press latency did not move.

Options that exist but are off by default:

- `shinefx`: the shine sweep over a focused home capsule moves a wider copy of its gradient with a transform instead of
  animating `background-position`. Same look. A held D-pad gets faster (home 24.1-30.2 to 29.9-37.8 frames per s) but every
  single press gets slower (411-422 to 447-451 ms), probably because the sweep becomes its own five-capsule-wide layer.
- `focusfx`, `focusquiet`, `focusstill`: no shine sweep, instant focus ring, brightness and shadow. Press to present on the home
  screen 198-209 ms against 229-239, but a visible change of look.
- `focusfirst`, `focusecho`: the frame with the new focus comes 50-60 ms sooner on the home screen (about 40 ms in the
  library), but the hero art and game details follow a frame or more later. The total work and the frame rate are
  unchanged.

### Where a press goes

One single press on the home screen, from the key edge to the frame on screen (about 430 ms): input, InputPlumber and the
IPC to the page take about 5 ms together; Steam's carousel scroll animation then runs 160 ms before focus moves; one page
task (React render 100-130 ms, style 32-49 ms, paint 13-17 ms) commits the frame 160 ms later; raster, GPU draw and swap
take 100 ms. The page task is CPU-bound (thread time is 85-95 % of wall time at 1.99 GHz), and the scroll animation is
Steam's design. For 1.2 s after a press the page's main thread is 80 % busy.

Releasing a held D-pad reaches the controller report in 0.8 ms but the page 149-628 ms later (median 242), because the page
is busy re-rendering each repeat and Steam's held-direction repeat is a timer in the page: every hold moves one card too
far. Polling the Quick Access key every 16 ms instead of 60 (ADC key, `60-duodeck-stick-poll.rules`) is shipped and takes
30 ms off that key on average.

### Measured without gain

Each was measured against the shipped options in alternating fresh sessions and did not beat the spread, or was worse:

- Web helper flags: `--disable-gpu-rasterization` (with and without 3 raster threads: slower press to present),
  `--disable-gpu-vsync`, `--gpu-rasterization-msaa-sample-count=0`, ANGLE features
  `disableSyncControlSupport,disableTimestampQueries` (no X round trips for vsync: no gain), `--js-flags=--no-lazy-feedback-allocation`
  (slower).
- CSS and React changes: stopping the focus ring outline, capsule shine and shadow transition one by one; `lazyrect` (focus
  rect read in the next frame); `focushold`; `heroflat`; `herodim`; `mqfreeze` (Quick Access media queries fixed). Each was
  inside the spread. `cardlayer` (every home capsule its own layer) and `glowlite` with it were slower.
- Look changes: `capnofilter` made the capsule art about 11 % softer; `glowbake` made the glow darker (max 20 of 255).
- Pinning the page thread on its own CPU (rest of Steam on the other three, or gamescope, Xwayland and games left alone):
  slower. The page thread waits on the run queue for about a fifth of its run time, but the page task after a press is not
  what waits: the cost is the task's own work.
- Mesa: 26.3.1 as a separate build was inside the spread; Mesa main (27.0-devel) was slower (home held 18.4 against 26.1
  frames per s).

The GPU process main thread has no hot spot: ANGLE and Chromium 49 %, Mesa 28 %, kernel 20 %.
