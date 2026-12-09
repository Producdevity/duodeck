# Steam UI on the GPU

Three settings in `/etc/duodeck/session.conf` decide how Steam's web UI (`steamwebhelper`) draws. Restart
`steam-session.service` after changing any of them.

| Setting | Default | Effect |
| --- | --- | --- |
| `CEF_GPU` | `1` | The UI draws on the GPU through Panfrost. `0` switches to software rendering (SwiftShader) |
| `WEBHELPER_EXTRA_ARGS` | `--use-angle=gles` | Chromium draws through OpenGL ES: about 8 % more frames on the home screen, none over a game. `duodeck-steam` drops `--use-angle=*` when `CEF_GPU` is not 1 (it crashes the GPU process twice at start) |
| `STEAM_UI_LIGHT_EFFECTS` | `1` | Long decorative animations stop and background blurs become opaque panels ([Light effects](#light-effects)) |

Measured on the RG DS with Mesa 26.3.1, gamescope 3.17.0 and the Steam client beta of 2026-11-27, signed in.

## GPU rendering

Compared with software rendering, the GPU gives the full-screen UI 1.7 to 2.2 times the frames and video 2.4 times.
Games run the same, memory is the same or lower, and start-up is not slower. Frames on screen per s, GPU off against on:

| | GPU off | GPU on |
| --- | --- | --- |
| Home, D-pad left and right | 6.1-6.4 | 13.0-14.3 |
| Library, scrolling | 5.2-5.3 | 9.0 |
| 640x360 video in the UI | 6.6-7.0 | 16.5-16.7 |
| Cold session start to home screen | 50.0-50.5 s | 46.5-47.8 s |

- With software rendering, Quick Access over a game blacks out the screen left of the menu.
- Night mode works in both modes; colour management stays off and Night mode uses the display's gamma table (Quick
  Access over Balatro with Night mode on: 33.4 fps instead of 20.1; [packages/gamescope/README.md](../packages/gamescope/README.md)).
- Known cost: moving through Quick Access draws about 30 % fewer frames with the GPU and uses about 9 points more CPU
  on the home screen. The game's own frame rate does not change.
- No per-game switch: the flags are read when `steamwebhelper` starts, so switching would restart the UI under the game
  (about 45 s) and bring back the black area.

### SteamOS client mode (`STEAMOS=1`)

Client mode (`-steamos3 -steampal -steamdeck`) gives Quick Access > Performance its overlay level slider and the power
menu. It costs about 2 of 16 frames per s on the home screen. `-steampal` alone is free but leaves only an FPS counter.

### Quick Access over a game

With linear client buffers (`GAMESCOPE_LINEAR_CLIENT_BUFFERS=1`, gamescope patch 0012) gamescope does not composite: the
game (`Smart1`), the menu (`Esmart1`) and mangoapp's layer (`Esmart0`) each get a display plane. Balatro at its main menu
runs at 35 fps with the menu closed and the same with it open and still. Moving through it drops the game to 26 fps: the
web helper and Xwayland then share the CPU (all four cores about 93 % busy) and the GPU core with the game. With
composition forced (`composite_force 1`) it runs at 23 with the menu still and 22 moving.

Every flip is a vblank-synced, non-blocking atomic commit: no `PAGE_FLIP_ASYNC` in about 11700 commits, the kernel
reports no async flip support on this display, and tearing is not enabled. Buffers are reused at least 37 ms after the
flip that replaced them, so a flip never scans out a buffer that is still being written.

## Web helper flags

ANGLE on OpenGL ES is the only flag change that beat the run-to-run spread. Not shipped, because inside the spread or
worse: `--use-gl=egl`, `--disable-frame-rate-limit`, CPU raster on ANGLE, `mesa_glthread`, `--disable-gpu-vsync`,
`--disable-smooth-scrolling`, `--num-raster-threads=3`, `--enable-zero-copy`, a higher priority for the web helper, Steam's
Reduce Motion, pinning the page thread to its own CPU, and other Mesa builds.

The frame time goes to render passes that come from Steam's CSS (12 backdrop blurs, 13 blur/saturate/brightness filters,
11 multiply blends, 3 masks and 44 opacity groups on the home page). Command-line switches cannot change that;
[Light effects](#light-effects) does.

## Performance overlay

With `PERF_OVERLAY=1` gamescope runs MangoHud's `mangoapp`. It cost Steam's UI about a sixth of its frames, fixed by two
patches in `packages/mangohud`:

- `0002`: mangoapp drew and swapped at the display rate after the first frame message. It now draws once per frame of
  the app, as MangoHud's master does.
- `0003`: while the UI has focus the HUD is empty, yet each UI frame still sent a cleared frame through Xwayland and
  gamescope. It now sends one and waits until the HUD has something to show.
- `0004`: mangoapp redrew for every frame of the app. It now redraws when the sampling period updates the values, and at
  most every 80 ms while the level draws graphs. Over a 60 fps game, level 1 costs about 100 ms/s of CPU in mangoapp,
  Xwayland and gamescope instead of about 360 (Mindustry, Brotato).
- `0005`: the keybind check asked X for the keymap once per keybind, and three gamescope root properties were read by
  round trip. Now one keymap query per check and the properties arrive as events on a second X connection. mangoapp
  also skips the GL draw and swap when ImGui's draw data is unchanged. Level 1 over a 60 fps game costs about 55 ms/s
  in the three processes instead of about 100 (Mindustry, Brotato); fps unchanged.

Overlay at level 1, home screen with D-pad left and right: 35.9 frames per s after against 30.4 before; idle CPU 12-13 %
against 17-21 %. Over a game the gain is within the spread.

## Light effects

### Why the idle home screen draws 20 frames per s

Two CSS animations keep the UI drawing: the hero art zooms slowly (25 s, forward and back) and the focus outline pulses
(1.2 s, 20 times). Each D-pad move restarts both. After one press the home screen drew 21-22.6 frames per s at 61 % CPU
(all four cores) for about 50 s; with the animations stopped, 27 frames in 30 s at 9 %. Background blurs are the
large cost while moving, because each is an extra render pass. The GPU clock is not the limit. Steam's Reduce Motion
setting stops only the hero zoom and 2 of the 12 blurs.

### How it works

Steam's files cannot be edited (its checksum pass reinstalls the client), and `steamwebhelper.sh` starts the browser as
`taskset 0x7c steamwebhelper` (the Steam Deck's cores 2-6, only 2 of this CPU's 4). `steam-shims/taskset`, first on `PATH`,
takes over when the command taskset is given is the web helper, whatever mask precedes it; any other `taskset` call goes
to the real one. It:

1. makes two FIFOs in a private directory under `$XDG_RUNTIME_DIR` and opens them read-write as fds 3 and 4;
2. starts `/usr/lib/duodeck/steam-effects <options> <dir>`, which opens the FIFOs and removes the directory;
3. starts the web helper with no core mask (all four cores), `--disable-hang-monitor`, the `--enable-features` list
   below, `WEBHELPER_EXTRA_ARGS`, `--remote-debugging-pipe` (DevTools over fds 3 and 4, no port) and
   `LD_PRELOAD=/usr/lib/duodeck/steam-devtools-pipe.so`.

Setting the affinity from the session (a systemd unit, a cpuset) cannot replace the shim: those only narrow a mask, so the
web helper would keep Valve's, and the arguments and the pipe have to be there when the browser starts.

`steamwebhelper` closes inherited fds above 2 when it starts. The preload library (`rootfs/src/steam-devtools-pipe.c`)
keeps 3 and 4 open in the browser process only, then removes itself from `LD_PRELOAD` so child processes and games do not
load it. A bash coproc cannot carry the pipe (bash marks its fds close-on-exec).

With or without light effects, the web helper's `--enable-features` list gets `AllowUndamagedNonrootRenderPassToSkip`
appended, so the compositor reuses filter, mask and blend passes whose content did not change.

`steam-effects` attaches to each Steam UI window (`about:blank` page targets, never web pages) and adds one style element
built from the window's own stylesheets, so it follows Steam's renamed classes. All windows share one renderer thread and
load the same three sheets (about 25 000 rules), so what a window finds in a sheet is cached in Steam's `localStorage`
(keyed by sheet URL, rule count, script version and options). Scanning every window held that thread for about 38 s per
start and froze the start-up movie ([Start-up movie](steam-startup.md#start-up-movie)).

Each option checks the running client for what it changes and stays off where that is missing, which a Steam update can
cause. CSS options apply only while the style sheets still have every class their rules name; the options that rewrite
Steam's own rules count the rules they matched; the script patches look for the modules and functions they wrap and
give up after 2 minutes. `steam-effects` logs the result once per option and state in `logs/steamwebhelper.log`, after
the client build: `steam-effects: <option> on|off[: reason]`. No list of known builds is kept. An option that is off
leaves the UI as Steam ships it.

If `steam-effects` dies, the browser keeps running and open windows keep their style; later windows stay stock until the
web helper restarts. It works with `CEF_GPU=0` and with `CDP_PORT` empty.

`steam-effects` also relays the pipe for root: a Unix socket at `$XDG_RUNTIME_DIR/steam-devtools.sock` accepts uid 0
only. Messages are DevTools JSON followed by a NUL byte. A client reaches a window with `Target.attachToTarget`
(flattened) and its `sessionId`; replies and events go only to the client that asked, and its sessions detach when it
disconnects.

Options (the script's header lists them all). `STEAM_UI_LIGHT_EFFECTS=1` runs every option in this table;
`STEAM_UI_LIGHT_EFFECTS=0` keeps only `launchwait`, `holdrelease` and `protondefault`, plus the pipe and relay.

| Option | What it does |
| --- | --- |
| `anim` | Animations that run 10 s or longer in total get `animation: none` |
| `backdrop` | `backdrop-filter: none`; a translucent background becomes more opaque (alpha a becomes 1 - (1 - a) x 0.4, at most 0.95), a panel with only a darkening blur gets a dark background |
| `rvscroll` | react-virtualized lists keep `pointer-events` while scrolling (toggling it restyled about 250 elements, twice per move) |
| `navpin` | Steam's focus mode stays on the controller after mouse, touch or trackpad input (the first D-pad press after those took about 1 s) |
| `phfocus` | Drops the `.gpfocuswithin` entry of a `::placeholder` rule that also has `:focus-within` (it restyled about 930 elements on each Quick Access open and close) |
| `roothas` | `:root:has()` rules are matched through an attribute on the root, so DOM changes do not recheck them |
| `blurfade` | The blurred focus glow behind capsules appears and goes without its .4 s fade |
| `glowoff` | The blurred copy behind a focused home capsule or library cover (its soft halo) is not drawn: one blur pass less on every frame of a move |
| `heroshade` | The hero art's `brightness(50%)` filter becomes a 50 % black layer (same look, one render pass less) |
| `barclip` | On a game's page, content scrolled under the 40 px status bar is clipped at the bar |
| `moviegutter` | The blurred copy Steam plays under the start-up movie, to fill the sides of screens wider than 16:9, is not played on narrower screens |
| `launchwait` | Not an effect. Holds game launch events until the game's overview is loaded and the UI has left `/login` (at most 120 s). A launch that reaches the UI earlier (a game started while Steam is still loading) otherwise stalls at `ShowInterstitials` until Steam restarts |
| `holdrelease` | Not an effect. A held direction stops repeating when the controller releases it: `steam-effects` reads InputPlumber's virtual Steam controller and, when neither D-pad nor left stick holds a direction (the stick counts from 60 %, Steam releases it below 62 %), sends F21-F24 key-ups to `SharedJSContext`, which the page handles before Steam's own release message. If the page's repeat generator is not found within 2 minutes it does nothing |
| `protondefault` | Not an effect. When a game's download starts and Steam has picked one of Valve's Protons for it (priority below 250, the user's own choice), the game is set to DuoDeck's Proton. Valve's fails in Direct3D 10 and 11 games here |

Off by default: `shinefx` (a held D-pad gets faster, every single press slower), `focusfx`, `focusquiet`, `focusstill`
(visible change of look), `focusfirst`, `focusecho` (the new focus shows 50-60 ms sooner but the hero art and details
follow a frame or more later).

Steam itself sends a direction's release when either the D-pad or the stick lets go of it, even if the other still
holds it.

### Results

Shipped options against `STEAM_UI_LIGHT_EFFECTS=0` (`CEF_GPU=1`, three rounds of alternating fresh sessions):

| | `0` | `1` (default) |
| --- | --- | --- |
| Home, D-pad left and right: frames per s | 14.4-15.5 | 23.9-25.7 |
| Library, scrolling: frames per s | 9.3-9.9 | 29.9-31.8 |
| Quick Access on home, D-pad up and down: frames per s | 20.1-20.4 | 27.2-28.8 |
| Home, 30 s after one D-pad press: frames drawn | 837-858 | 27-34 |
| Same: CPU, all 4 cores | 72 % | 16-21 % |
| Same: GPU temperature | 58.9-60.0 °C | 48.9-50.6 °C |

Blurred panels show as darker solid panels. `glowoff` added about 13 % on the home screen (mean 34.5 against 30.5 frames
per s) and 14 % in the library.

## Navigation speed

One single press on the home screen takes about 430 ms from key edge to the frame on screen: about 5 ms for input,
InputPlumber and IPC; 160 ms of Steam's carousel scroll animation before focus moves (Steam's design); 160 ms for one
CPU-bound page task (React, style, paint); 100 ms for raster, draw and swap.

- Quick Access opens settled in 1122-1214 ms (1335-1376 ms with `anim,backdrop` alone) and closes in 745-876 ms
  (921-967 ms). A held D-pad on the home screen went from 18.3-21.5 to 28.2 frames per s with
  `AllowUndamagedNonrootRenderPassToSkip` and `heroshade`.
- Steam repeats a held direction with a timer in the page (400 ms, then every 50 ms), and its release waits behind other
  page messages, so the repeat could run once more. Stock, 10 of 18 holds on the home screen moved one card too far; with
  `holdrelease`, 0 of 18. On the library grid, Quick Access and Settings lists 42 of 108 stock holds had a late repeat
  against 1 with `holdrelease`.
- Polling the Quick Access ADC key every 8 ms instead of 64 took about 28 ms off that key on average. The device tree
  now polls the sticks and `adc_keys_home` every 4 ms (`devices/anbernic-rg-ds/patches/0003-*`).

While navigating, all four cores are 88-93 % busy at 0.12-0.15 instructions per cycle, about half the cycles waiting on
memory loads and a third on instruction fetch; no single function stands out. Xwayland copies each Steam UI frame instead
of flipping it, because the web helper draws into a 32-bit child of a redirected window.
