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

- The Quick Access row was measured before linear client buffers. With them the game holds about 34 fps with the GPU on
  ([Web helper flags](#web-helper-flags)).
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
from 3 % to 14 % at the same time. The game's own frame rate does not change.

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

ANGLE on OpenGL ES (`--use-angle=gles`, the default) is the only flag change that beat the run-to-run spread on the home
screen (the 8 % in the table at the top), and it is not worse anywhere. `--use-gl=egl`, `--disable-frame-rate-limit`,
CPU raster on top of ANGLE, `mesa_glthread=true`, `--disable-gpu-vsync`, `--disable-smooth-scrolling`,
`--num-raster-threads=3`, `--enable-zero-copy`, a higher priority for the web helper and Steam's Reduce Motion setting
were inside the spread or worse, so none is shipped. With `CEF_GPU=0` the `--use-angle` flag makes the GPU process crash
twice at start before Chromium uses SwiftShader.

The frame time goes to render passes that come from Steam's CSS: 12 backdrop blurs (two of 8 px over large areas, ten of
100 px), 13 elements with blur, saturate and brightness filters (the focus glow, which `glowoff` removes), 11 multiply
blends, 3 masks and 44 opacity groups on the home page. Command-line switches cannot change that;
[Light effects](#light-effects) does.

Quick Access over a game (Balatro at its main menu, three rounds): the game runs at 33.6-35.4 fps alone, about 34 with
the menu open and still, and 26-28 while moving through it ([Performance overlay](#performance-overlay)). With linear
client buffers gamescope shows the menu on its own display plane; before that it composited the menu on the GPU and the
game dropped to about 28 with the menu still (see `packages/gamescope/README.md`).

## Performance overlay

With `PERF_OVERLAY=1` gamescope runs MangoHud's `mangoapp`. It cost Steam's UI about a sixth of its frames, fixed by two
patches in `packages/mangohud`:

- `0002`: once the first frame message came, mangoapp drew and swapped at the display rate, because it never cleared
  the flag. It now draws once per frame of the app, as MangoHud's master branch does.
- `0003`: while Steam's UI has focus the HUD is empty, yet each frame of the UI still sent a cleared mangoapp frame
  through Xwayland and gamescope. It now sends one cleared frame and waits until the HUD has something to show.

Overlay at level 1, old against new mangoapp in three alternating pairs, frames per s, mean (range):

| | Before | After |
| --- | --- | --- |
| Home, D-pad left and right | 30.4 (26.6-33.3) | 35.9 (35.3-36.5) |
| Quick Access on home, D-pad up and down | 31.3 (30.8-31.8) | 34.8 (34.3-35.2) |
| Home idle, CPU of all 4 cores | 17-21 % | 12-13 % |
| Quick Access over Balatro, still: game fps | 31.8-35.1 | 34.8-35.3 |
| Quick Access over Balatro, D-pad up and down: game fps | 24.8-25.7 | 19.7-28.3 |

The Balatro rows are three rounds in one session before and in two sessions after; five of the six rounds after ran at
26.1-28.3, so over a game the gain is within the spread. While navigating on the home screen, Xwayland's CPU drops from
22-24 % to 14 % of a core. Over a game the HUD draws and updates as before.

## Light effects

### Why the idle home screen draws 20 frames per s

Two CSS animations in Steam's home screen keep the UI drawing, not any process. The hero art behind the selected game
zooms slowly (25 s, forward and back, so 50 s per move) and the focus outline pulses (1.2 s, 20 times). Each D-pad move
starts both again. Idle on the home screen after one press: 21-22.6 frames per s and 61 % CPU of all four cores for about
50 s. With the animations stopped: 27 frames in 30 s and 9 % CPU.

Background blurs (`backdrop-filter`) are the large cost while moving, because each is an extra render pass over the area
behind it; the animations are the idle cost and the cost behind Quick Access. The GPU
clock is not the limit (fixed at 800 MHz the frames are the same); with the shipped effects Quick Access on the home
screen runs the GPU at about 370 MHz instead of about 570. Steam's own Reduce Motion setting only stops the hero zoom and
2 of the 12 blurs, and could not be set from `localconfig.vdf`.

### How it works

Steam's files cannot be edited: its checksum pass reinstalls the client. `steam-shims/taskset` is already first on `PATH`
for the web helper start. It:

1. makes two FIFOs in a private directory under `$XDG_RUNTIME_DIR` and opens them read-write as fds 3 and 4, so opening
   them never blocks;
2. starts `/usr/lib/duodeck/steam-effects anim,backdrop,roothas,rvscroll,navpin,phfocus,blurfade,glowoff,heroshade,barclip,moviegutter,launchwait,holdrelease <dir>`
   (only `launchwait,holdrelease` with `STEAM_UI_LIGHT_EFFECTS=0`), which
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
stylesheets. All windows run on one renderer thread, and each loads the same three sheets (about 25 000 rules), so
what a window finds in a sheet is kept in Steam's `localStorage` under the sheet's URL, rule count, the script's
version and the options; the next window, and the next Steam start, rewrite only the rules found. Scanning every window
held that thread for 4-11 s per window during start, about 38 s in all, and froze the start-up movie
([Start-up movie](steam-startup.md#start-up-movie)). The options are listed in the script's header; the default set is:

| Option | What it does |
| --- | --- |
| `anim` | Animations that run 10 s or longer in total get `animation: none` |
| `backdrop` | `backdrop-filter: none`; a translucent background behind it becomes more opaque (alpha a becomes 1 - (1 - a) x 0.4, at most 0.95), a panel with only a darkening blur gets a dark background |
| `rvscroll` | react-virtualized lists keep `pointer-events` while they scroll. Toggling it restyled about 250 elements, twice per move |
| `navpin` | Steam's focus mode stays on the controller after mouse, touch or trackpad input. The first D-pad press after those added `Focusable` to about 180 panels (about 960 elements, close to 1 s) |
| `phfocus` | Drops the `.gpfocuswithin` entry of a `::placeholder` rule that also has `:focus-within`. It made Chromium restyle about 930 elements (150-310 ms) on each Quick Access open and close |
| `roothas` | `:root:has()` rules are matched through an attribute on the root, so DOM changes do not recheck them |
| `blurfade` | The blurred focus glow behind capsules appears and goes without its .4 s fade, which redrew a layer scaled about 20 times every frame (60-70 ms GPU per focus frame) |
| `glowoff` | The blurred, saturated copy behind a focused home capsule (3 px) or library cover (50 px, a yellow halo) is not drawn: one blur pass on every frame of a move |
| `heroshade` | The hero art's `brightness(50%)` filter becomes a 50 % black layer. Same look (max difference 2 of 255), one render pass less |
| `barclip` | On a game's page, content scrolled under the 40 px status bar is clipped at the bar. The page stops scrolling when the sticky tabs reach the top, which left the Steam Cloud line behind the clock and icons. CSS scroll-driven animation: no script and no work at rest |
| `moviegutter` | The blurred copy of the start-up movie that Steam plays under it, to fill the sides on screens wider than 16:9, is not played on narrower screens, where the movie covers it. It doubled the decoding and added a blur pass |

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

`launchwait` is not an effect. Steam's UI answers a launch's `ShowInterstitials` step from the game's app overview,
which it loads 5-15 s after it registers for game actions. A launch that reaches the UI in between (a game started
while Steam is still loading, not from the Play button, which appears later) throws in Steam's handler and waits at
`ShowInterstitials` until Steam restarts. `launchwait` holds game action events and `GetActiveGameActions`, in order,
until the game's overview is loaded and the UI has left its login route (at most 120 s), so such a launch starts once
Steam is ready. The overviews load while the UI still shows `/login`; a start released then opens the game's page on top
of `/login`, Steam's login redirect replaces that page with home, and B on home went back to `/login`: a spinner that
stayed.

`holdrelease` is not an effect either. Steam repeats a held direction with a timer in the page and stops it when its
release message arrives (see [Where a press goes](#where-a-press-goes)). `steam-effects` reads InputPlumber's virtual
Steam controller (`hidraw`, Valve's vendor id). When neither the D-pad nor the left stick holds a direction any more, it
sends that release to `SharedJSContext` as an F21-F24 key-up, keys Steam does not map. Steam's UI presses a direction
from the left stick at 65 % deflection and releases it below 62 %; the watcher counts the stick as holding from 60 %, so
it never sends a release before Steam would. Key events take Chromium's input queue, so the page sees them before
Steam's own message. The page script finds Steam's repeat generator by what it does (a class with `DispatchButtonDown`
whose generator calls `setInterval`), not by name, and stops it on that key-up. If no such generator is found within 2
minutes it adds nothing, and Steam repeats as before.

Steam itself sends a direction's release when either the D-pad or the stick lets go of it, even if the other still holds
it, so holding both and letting go of one stops the repeat, with or without `holdrelease`.

`STEAM_UI_LIGHT_EFFECTS=0` turns the effects off; the pipe, the relay, `launchwait` and `holdrelease` stay.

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

`glowoff` on top of the other defaults, four alternating fresh sessions (22 s of D-pad presses each), frames on screen per s:

| | Without | With |
| --- | --- | --- |
| Home, D-pad left and right | 28.3-33.5 (mean 30.5) | 33.4-36.2 (mean 34.5) |
| Library, D-pad down and up | 31.6-32.8 (mean 32.3) | 34.6-38.6 (mean 36.9) |
| Quick Access on home, D-pad up and down | 26.4-28.5 (mean 27.9) | 25.2-29.7 (mean 27.7) |

Hiding only the 3 px glow of the home screen gave about 5 % on the home screen, inside the spread. The home screen looks the
same (the glow is not visible at rest); the focused library cover loses its soft halo.

## Navigation speed

Moving between game cards on the home screen took about 0.6 s from press to the new focus on screen, and a held D-pad
moved 2 cards per s. The `steam-effects` options above that cut work (`rvscroll`, `navpin`, `phfocus`, `blurfade`,
`roothas`) address the causes: Quick Access opens settled in 1122-1214 ms instead of 1335-1376 ms with `anim,backdrop`
alone and closes in 745-876 ms instead of 921-967 ms, and the largest style recalculation on open and close drops from
933 and 937 elements to 211. Frames per s stay the same. Press latency is set by work on Steam's page thread (below).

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

One single press on the home screen takes about 430 ms from the key edge to the frame on screen. Input, InputPlumber and
the IPC to the page take about 5 ms; Steam's carousel scroll animation then runs 160 ms before focus moves; one
CPU-bound page task (React render, style, paint) commits the frame 160 ms later; raster, GPU draw and swap take 100 ms.
The scroll animation is Steam's design.

Steam repeats a held direction with a timer in the page: 400 ms, then every 50 ms. The release reaches the controller
report in under 1 ms and the web helper's renderer within about 6 ms. There it waits behind Steam's other messages to
the page, which Chromium runs one per task, between frames that take 100-400 ms while a card scrolls. The repeat timer
is older in the queue, so it runs first and starts one more move. In one traced 1.0 s hold, the release came at 1005 ms,
the extra move started at 1642 ms and Steam's release ran at 1712 ms. Stock, 10 of 18 holds (0.6, 1.0 and 1.5 s) moved
one card too far, more often the longer the hold. With `holdrelease`, 0 of 18 did, measured alternately on the home
screen. Taps, the moves made while held and the first repeat (429 ms against 433 ms) stayed the same.

The same A/B on the library grid, Quick Access and a Settings list (6 holds each way at 0.6, 1.0 and 1.5 s): a repeat
that Steam's schedule made due after the release still ran in 8, 21 and 13 of 36 holds stock, and in 1, 0 and 0 with
`holdrelease`. The left stick held on the library grid went from 3 of 36 to 0. In the remaining hold the repeat was due
14 ms after the release, and the busy page got the release 53 ms after it. A repeat due just before the release can
still start a few ms after it, as stock. Taps (one move) and the first repeat (411-421 ms) did not change.

The device tree polls the Quick Access key (an ADC key) every 8 ms instead of 64
(`devices/anbernic-rg-ds/patches/0003-*`), which takes about 28 ms off that key on average.

### Measured without gain

Further web helper flags and ANGLE features, more CSS and React changes, look changes, pinning the page thread on its
own CPU and other Mesa builds (26.3.1 as a separate build, Mesa main) were each measured against the shipped options in
alternating fresh sessions and did not beat the spread, or were worse.

### Where the CPU time goes

While navigating, all four cores are 88-93 % busy and run at 0.12-0.15 instructions per cycle. About half of all cycles
wait on memory loads and a third on instruction fetch (26 instruction cache refills per 1000 instructions, in
Chromium's code). Page table walks are rare, so huge pages would gain little. No single function stands out.

Xwayland copies each Steam UI frame instead of passing Chromium's buffer on. The web helper draws into a 32-bit child
of a redirected 32-bit window, and Xwayland only flips a window whose pixmap is the toplevel's. A test client with
the same window tree copies too, and costs Xwayland about 5 % of a core more at 38 frames per s than one that flips.
