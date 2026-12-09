# gamescope for PanVK on Mali-G52

Arch's gamescope 3.17.0 with twenty-one patches. The first six are for the RG DS GPU (Bifrost v7, Mesa 26.3 PanVK);
the next two drive its second screen.

| Patch | Why |
| --- | --- |
| `0001` makes `nullDescriptor` optional | PanVK has `VK_EXT_robustness2` only on arch 10 and newer, so stock gamescope cannot create a Vulkan device. Without it, unbound slots get small dummy images. `composite.h` now detects an unbound LUT by its size, because a dummy image would pass the old check. |
| `0002` skips a render-only primary node | PanVK reports Panfrost's own card node. The DRM backend now falls back to the display device. |
| `0003` bounds the uniform buffer range | Stock gamescope binds its 8 MiB upload buffer with `VK_WHOLE_SIZE`, above `maxUniformBufferRange`. On arch 7 PanVK has 12 bits for the size, the excess spills into the address, and the screen stays black. |
| `0004` allows uncached mappable memory | PanVK on this GPU has no memory type that is both coherent and cached. Without the patch, `gamescopectl screenshot` crashes gamescope. |
| `0005` locks around closing the display device | At exit one thread closed the KMS device through libseat while another was reading the same seatd socket, so gamescope could abort or hang. |
| `0006` turns the blank overlay layer off | In a DRM session gamescope keeps a transparent full-screen layer above the game so the Steam overlay appears without a stutter. The RK3568 display hardware cannot show that pair directly, so every frame was composited. `gamescopectl paint_blank_overlay 1` restores the layer. |
| `0007` shows one window on a second display | The DRM backend drives one connector. `--secondary-output` gives the other panel to one window. See [Second screen](#second-screen). |
| `0008` lets a companion window have the second display | A program marked as a companion gets the panel even when it is alone and on Steam's own X server. See [Companion window](#companion-window). |
| `0009` writes the root focus properties only when they change | Each focus pass rewrote eight root properties, even unchanged. Every write is an X event for Steam's client and for mangoapp, which never read its events before our MangoHud patch. While the focus was recomputed on every frame, mangoapp grew by about 300 MB per hour of play. |
| `0010` keeps damage on the second display from refocusing | A game that draws both screens, such as DraStic, damages its second-screen window after its main one on every frame. That passed the main window in damage order, so the focus was recomputed on every frame although the second-screen window is never a focus candidate. |
| `0011` lets the session replace Steam's "touch disabled" mode | Steam sets touch mode 5 (disabled) for every game whose Steam Input layout is a gamepad one, and gamescope then drops every touch, so a game's own dialogs cannot be tapped. `--touch-disabled-mode` names the mode used instead; `duodeck-session` passes `GAME_TOUCH_MODE` from `session.conf`. See [Touch](#touch). |
| `0012` can offer clients only linear buffers | The RK3568 shows compressed (AFBC) buffers only on its `Cluster` planes, and the main panel has one. With `GAMESCOPE_LINEAR_CLIENT_BUFFERS=1` gamescope offers games and Steam only the linear modifier, so Quick Access over a game gets its own plane instead of being composited. `session.conf` turns it on. See [Linear buffers](#linear-buffers). |
| `0013` draws Night mode with the display's gamma table | gamescope 3.17 tints only in its composite pass, so a game or Steam's UI shown straight on a plane stayed untinted, and turning the colour pass on for the tint took Quick Access over a game from 29 to 20 fps. While colour management is off, the tint goes into the main panel's CRTC `GAMMA_LUT`. A test-only commit checks each new table first, because a property the kernel rejects on a real flip would make gamescope exit. The second panel is not tinted. |
| `0014` holds a touch click until the game has drawn the pointer move | In a click mode gamescope moved the pointer to the touch and pressed the button at once. Unity menus, such as DREDGE's title menu, act only on the item hovered in an earlier frame, so a tap did nothing. The press now waits until the focused window has committed `touch_click_frames` frames (default 4; frames already queued at the move count too) after the move, and the release as many after the press. A window that draws nothing gets the press after 300 ms, any window after 2 s. See [Touch](#touch). |
| `0015` gives a game's Xwayland a second monitor | A dual-screen program (BioShock, for one) looks for its second screen as a second display of its X server. Under one Xwayland, SDL saw a single display and the program never opened a second window. While `GAMESCOPE_SECOND_MONITOR` (width, height) is set on a game server's root window, that server gets a second headless output to the right of the main one, so RandR and SDL report two displays, and a window the program puts there is shown on `--secondary-output`. See [Second monitor](#second-monitor). |
| `0016` warms up the pipeline cache on idle CPU | gamescope compiles every composite variant ahead of use in a background thread at its own priority. On four Cortex-A55 cores that kept one core busy for minutes, competing with Steam's start-up. The thread now runs at `SCHED_IDLE`; variants are still compiled on first use. From SteamOSXX (`8635725`). |
| `0017` reports native Wayland windows to Steam | A game that draws as a native Wayland client (xdg-shell) got its Steam app ID like an X11 game, but gamescope listed only Xwayland windows in `GAMESCOPE_FOCUSABLE_APPS` and `GAMESCOPE_FOCUSABLE_WINDOWS`. Steam puts a game's app ID behind its own (769) in `GAMESCOPECTRL_BASELAYER_APPID` until the game's window is listed, so the game ran behind Steam's launch spinner. Mapped xdg toplevels are now listed, with window IDs that have the top bit set (X11 IDs never do), and Steam moves the game in front as for an X11 game. A mixed X11/xdg focus comparison no longer reads Xwayland state from the xdg window. From gamescope pull requests 2314 and 2506 (both open upstream). |
| `0018` takes xdg commits before the window list | A native Wayland game sometimes stayed black for good: its window mapped between steamcompmgr's refresh of the xdg window list and its read of the queued commits, so the first buffer was dropped ("waylandres but no win") and never got a frame callback. The game's next `eglSwapBuffers` (swap interval 1) then waited forever. Commits are now taken before the list is refreshed, and a window joins the list once initialised. A test client that maps 300 windows lost 2 first frames with 1.15 and none of 1,300 with 1.16. |
| `0019` publishes the app's frame times in shared memory | mangoapp's message queue gives each message to one reader, so a second reader took about half of mangoapp's messages. gamescope now also writes the frame time the legacy mangoapp stream carries, with the app ID of the window that drew the frame, into a ring in `$XDG_RUNTIME_DIR/gamescope-frames` (16-byte header, 256 slots of 16 bytes: frame number, interval in microseconds, app ID) that any number of processes can map read-only. |
| `0020` gives the second display to the companion while a Steam overlay is open | The game's window held the second display even while Steam's menu or Quick Access covered the main screen, so the bottom screen showed the game behind a menu it could not reach. While Steam's overlay window takes input (`STEAM_OVERLAY` set, `STEAM_INPUT_FOCUS` non-zero, opacity above 0), a companion has the display and the game's window waits off both screens. It returns when the overlay stops taking input, however it was closed. See [Companion window](#companion-window). |
| `0021` encodes composited layers while colour management is off | The composite shaders sample layers as linear light and leave the encoding to the colour LUTs and the output step. With colour management off neither runs, so every composited frame was darker than the same buffer on a plane: a tap on Portal's pause menu, which shows the cursor and makes gamescope composite, dimmed a mid grey from 103 to 41 for about 3 s. Each layer now returns to its own encoding, and a composited frame matches scanout in every pixel. |

`VK_EXT_physical_device_drm` needs no shim: PanVK 26.3.1 exposes it, so SteamOSXX's `vk-fake-drm.c` is not
used.

## Build and install

On an arm64 host with Docker:

```bash
packages/gamescope/build.sh
```

The package lands in `out/packages/`. Install it on the device with `pacman -U`, and add `IgnorePkg = gamescope`
to `/etc/pacman.conf` so a repository update does not replace it.

PanVK ignores arch 7 GPUs unless `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1` is set for gamescope. This is Mesa's own
variable. As root from a console, with `XDG_RUNTIME_DIR` set:

```bash
PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1 seatd-launch -- gamescope --backend drm -- vkcube --wsi xcb
```

## Checked from source only (Mesa 26.3.1)

On arch 7, PanVK has Vulkan 1.3, DRM format modifiers with storage use on linear images, dma-buf import and
export, `VK_EXT_queue_family_foreign` and every other extension and feature gamescope enables.

## Tested on the RG DS

DuoDeck (Arch Linux ARM, kernel 7.2.11-duodeck, Mesa 26.3.1), DRM backend, 640x480 at 60 Hz on `DSI-2`.

- PanVK creates the device with the dummy images, and patch `0002` moves from `card1` to the display on `card0`.
- `vkcube` and fullscreen `glxgears` render correctly through Xwayland. `gamescopectl screenshot` works.
- Without `0003`, frames were presented at about 58 fps but the panel stayed black.
- gamescope compiles its shader variants in a background thread. Until they are cached this keeps one CPU core busy for
  minutes, then about 2 s on later starts.
- With `0005`, 40 of 40 exits were clean; without it, 2 of 10 aborted.
- Killing a PanVK client while it renders can log a GPU page fault in the client's own address space. The cause is PanVK
  in Mesa 26.3.1: on this GPU its submits list only some of the buffers a job uses, and the kernel releases a dead
  process's buffers before it stops its jobs. No GPU reset or job timeout was logged. DuoDeck does not patch Mesa for
  this.
- gamescope does not offer explicit sync. The display driver reports no syncobj support, and on this kernel the Panfrost
  node reports syncobjs but no timeline syncobjs, which the Wayland protocol needs. Upstream Linux declares the same
  in both drivers, so a newer kernel alone does not add it.

Not tested: games, buttons and sticks, video (NV12) layers, HDR, custom LUTs, dma-buf sharing, scaling filters and audio
capture.

## Frame rate

Cached shaders, no other load. The blank overlay layer was switched on and off inside one gamescope session. "Off" is
the package default. The GPU governor was `simple_ondemand` (200 to 800 MHz).

| 640x480 client | Layer on (1.2 behaviour) | Layer off |
| --- | --- | --- |
| `glxgears`, fullscreen | 20 to 23 fps, GPU mostly 600 MHz | 60 fps, GPU 200 MHz |
| `vkcube` (startup included) | 20.9 fps | 59.8 fps |
| `glxgears`, 300x300 window scaled to 480x480 | not measured | 60 fps, GPU 200 MHz |

- With the layer off, the game's AFBC buffer is on the `Cluster1` display plane. The display scales it, and gamescope
  used no measurable GPU time in the fullscreen run. This was read from the kernel's display state: the capture tool
  cannot read AFBC.
- With the layer on, gamescope composites. It needed a median 18.8 ms per frame at 600 MHz, longer than one 16.7 ms
  refresh, so a frame reached the screen only every third refresh (every second or third at 800 MHz).
- Composition by itself is fast enough: with the layer off and composition forced, or with a mouse pointer on screen
  (which also forces it), `glxgears` held 60 fps with the GPU at 800 MHz. Expect lower rates whenever a second
  full-screen layer is up, such as the Steam overlay.

Cost of composition with fullscreen `glxgears` (median draw time gamescope reports with `vblank_debug`): direct scanout
0.46-0.52 ms at 60 fps, one layer composited 8.27-8.55 ms at 60 fps, two layers composited 16.77-18.94 ms at 20 to 30
fps. gamescope used about 10% of one CPU core at 60 fps, so GPU time is the limit.

The same composite shader timed alone on PanVK (640x480 image, GPU at 600 MHz, `vkcompbench`): with colour management on
one layer costs 8.3-8.7 ms, which matches the figures above. With it off, as `duodeck-steam` sets it, one layer costs
3.3-3.9 ms and two layers 6.8 ms. A cheaper single-layer path for the colour-managed case (SteamOSXX patch 0008, 8.4 to
5.6 ms) makes no difference with it off (3.35 ms either way), so it is not carried. Dropping the colour transform matrix,
the bounds check and the output encode as well would save under 0.8 ms per layer.

## Touch

Checked by writing events into the two touch devices; no finger touched a screen.

- In passthrough mode (`--default-touch-mode 4`), an XInput 2 client received correct coordinates, both in a fullscreen
  window and in a scaled 300x300 window. A client that only handles core X11 events received nothing unless
  `--xwayland-force-touch-pointer-emulation` was added. In left-click mode (1) it received clicks.
- Without `--secondary-touch`, gamescope maps both touch panels to the main screen. If the second screen is not used, a
  udev rule that sets `LIBINPUT_IGNORE_DEVICE=1` on its panel stops this.
- With `DSI-2` as the main screen, the second panel is `platform-fe5e0000.i2c`. This comes from ROCKNIX's touch mapping
  and has not been checked by finger on DuoDeck.

Steam writes the touch mode for the focused game into the root property `STEAM_TOUCH_CLICK_MODE`. For a game with a
gamepad layout it writes 5 (disabled), and gamescope dropped every touch: DREDGE's Unity error dialog could not be
closed by a tap. With the mode set to 1 (left click) or 4 (passthrough), or with `GAME_TOUCH_MODE=1` in `session.conf`
(2 launches of 2), a tap closed it.

`session.conf` uses 1, the mode Steam itself sets for mouse layouts, because passthrough gives nothing to a game that
only reads core X11 events (see above). Modes Steam sets other than 5 are kept.

With mode 1 a tap reached DREDGE as a left click, but its title menu (Unity, about 5 fps there) ignored it: the pointer
moved and the button went down in the same instant, and the menu acts only on the item hovered in an earlier frame. A
hover first, then a tap, worked. `0014` holds the press for `touch_click_frames` frames of the focused window
(`gamescopectl touch_click_frames <n>`). With 0 (stock behaviour) or 2 frames a tap on Credits was ignored; with the
default 4 and a 2 s limit it opened Credits. Unity's error dialog still closes with a tap (WineD3D path).

DREDGE's "Begin" and "Skip" prompts are hold actions; a tap is not meant to work there.

## Second screen

Both panels are on one display controller, and gamescope is its master. A dual-screen program opens both windows on
gamescope's own X server, so gamescope has to put the second one on the second panel. gamescope offers no DRM leases and
its DRM backend drives one connector, so `0007` patches the backend: the window's buffer goes to the panel without a
copy.

```bash
gamescope --backend drm -O DSI-2 --secondary-output DSI-1 --secondary-touch fe5e0000.i2c -- <client>
```

| Option | Value |
| --- | --- |
| `--secondary-output` | Connector name. It must be connected and already have a CRTC. |
| `--secondary-touch` | Part of the touch device's udev sysfs path. The `ID_PATH` form (`platform-…`) does not match. The device must not have `LIBINPUT_IGNORE_DEVICE`. |
| `--secondary-title` | Case-insensitive regex. The default matches `Secondary`, `Sub`, `Bottom` or `Screen 2` as words, like ROCKNIX. |

- The newest matching window is resized to the panel, shown there and left out of the main screen's focus. With no
  match the panel is black.
- From 1.6, a window moves only if its process keeps another window for the main screen, so a game with a single
  window stays there even if its title matches.
- From 1.6, in a Steam session (`-e`) with two Xwayland servers, windows on the first one, Steam's own, never move.
- Internally gamescope leases the connector, its CRTC and two planes to itself, so the main output's code never
  uses them.
- Both windows overlap on the same X screen. gamescope raises the touched one before it delivers a touch.

### Companion window

For a program that only exists to run on the second screen, such as the bottom-screen app
(`rootfs/overlay/usr/share/duodeck/bottom-screen`). Added in `0008`, package 1.7.

| | |
| --- | --- |
| Mark | The window's `WM_CLASS` class is `DuoDeckCompanion` (the second string of `WM_CLASS`; the first is free). gamescope reads it when the window is mapped and when `WM_CLASS` changes. SDL3 takes the class from `SDL_APP_ID`, SDL2 from `SDL_VIDEO_X11_WMCLASS`; set both. |
| Eligible | Alone in its process or not, and on any Xwayland server, Steam's included. The title does not matter. |
| Priority | A window that matches `--secondary-title` and is not a companion, as before (newest first, only if its process keeps another window for the main screen, not on the first server), has the display. A companion has it while there is none. When the game's window goes, the newest companion returns. |
| Steam overlay | While Steam's menu or Quick Access is open, a companion has the display even if a game's window would, and the game's window stays off the main screen too. Steam's notifications do not count (its overlay window takes no input then). The display goes back to the game when the overlay window stops taking input, whichever way it was closed. Added in `0020`, package 1.19. |
| Main screen | A companion never takes part in main-screen focus, with or without a second output. It cannot cover Steam or a game. |
| Touch | As for any window on the second display: touches on that panel go to the window, so a companion gets them only while it has the display, and no companion receives touches meant for the main screen. |

The log line `window 0x... 'title' (companion) goes to the second display` shows when a companion takes the panel.

### Second monitor

For a program that looks for its second screen as a second display of its X server (BioShock, for one),
as on ROCKNIX's two-output sway. Added in `0015`, package 1.13.

| | |
| --- | --- |
| Request | `GAMESCOPE_SECOND_MONITOR` (CARDINAL, 32-bit: width, height) on the root window of a game's Xwayland server. `duodeck-port` sets it from the mode of `DUODECK_SECOND_OUTPUT` and removes it on exit. It is ignored on the first server in a Steam session, and while no `--secondary-output` is active. |
| Effect | The server gets a second headless output, `gamescope-2`, at x = the main output's width. RandR then lists two monitors, and SDL sees two displays. The root window is kept at the main monitor's size, so a program that sizes itself to the root stays on the main screen. |
| Routing | A window whose left edge is at or beyond that x goes to the second display, whatever its title, and is moved to the panel's origin. A title match (`--secondary-title`) still works as before. A window on the second monitor never takes part in main-screen focus. |
| Hand-back | The window replaces the companion on the panel while it exists. When it goes, the newest companion returns. |

### Display planes

On the RK3568, `video_port0` drives `DSI-1` and `video_port1` drives `DSI-2`. Each has its own primary plane
(`Smart0`, `Smart1`). The two `Cluster` planes take only compressed (AFBC) buffers, which is what the test
clients delivered. The patch takes `Smart0` and `Cluster0` for `DSI-1`; the main screen keeps `Cluster1`.
With both screens active, both windows stayed on direct scanout.

Azahar's two windows (a 3DS game): the main window on `Cluster1`, the bottom one on `Cluster0`, and gamescope's own GPU
time 0.00% in every run. The GPU load is Azahar's: vertex-tiler 56-60% and fragment 25-30% at 800 MHz, 40-52 fps. Planes
cannot make it cheaper.

### Tested

GL clients through Xwayland and `vkcube` through gamescope's Vulkan layer, `DSI-2` as the main screen. Plane use was
read from the kernel's display state. Touches were written into the event devices.

- Two 640x480 GL windows ran at about 60 fps, both on a `Cluster` plane, with gamescope at about 10% of one core (9%
  without the option). `vkcube` on the second screen with a GL window on the main one also ran at 60 fps.
- Taps on each panel, and one finger on each at once, reached the right window at the sent coordinates, motion included.
- A window renamed to `Secondary` while running moved to the second panel. When the second window closed the panel went
  black and touches there were ignored. A connector name that does not exist logs one error and gamescope runs
  normally. Exit is clean; the console came back on both panels.
- In the Steam session (`-e`, two Xwayland servers), the second window on `:1`, the server Steam gives to games, moved
  to the second panel while Steam kept the main screen, both on direct scanout at 59 to 60 fps.
- None of Steam's own windows (home, library, menus, Quick Access, search with the on-screen keyboard) moved to the
  second panel, and a tap or swipe on the second panel changed nothing there.
- Without `0012`, an overlay (Quick Access or the Steam menu) open over a game made gamescope composite the main panel
  (`Smart1`, XR24 linear) instead of scanning out (`Cluster1`, AFBC). Balatro dropped from 34.8 to 20.0 fps, and to
  28.9 fps with colour management off. [Linear buffers](#linear-buffers) removes that.

- Without an overlay gamescope uses no GPU time; Balatro is limited by its own fragment shading.
- A smaller game resolution is the cheap fix, because the display scales for free. With Steam's per-game resolution set
  to 480x360 (`SteamClient.Apps.SetAppResolutionOverride`), Balatro ran at 57.8 fps, its buffer still went straight to
  `Cluster1` and gamescope used no GPU. The picture is softer.
- When gamescope does composite, it and the game share the one GPU core, and the game waits for it: every frame took
  50 ms (three refreshes).
- Colour management off means the root property `GAMESCOPE_COLOR_MANAGEMENT_DISABLE` set to 1 on the first X server.
  gamescope then composites without its shaper and 3D LUTs, which are an identity on this SDR panel; `0021` keeps the
  composited picture equal to scanout. Scanout never applies them here: the display planes have no colour properties.
  `duodeck-steam` sets the property at start.
- With compressed buffers the menu got no hardware plane of its own. Steam's X server (`:0`) allocates the menu's
  640x480 buffer as AFBC, like the game's. On the RK3568 only the `Cluster` planes show AFBC; `Esmart0`, `Esmart1` and
  the `Smart` planes take linear buffers only. `Cluster0` is leased to `DSI-1`, so the main panel has a single AFBC
  plane. `0012` makes both buffers linear.
- Mesa settings do not give Steam uncompressed buffers: `PAN_MESA_DEBUG=noafbc` on Steam's web helper leaves the menu
  buffer AFBC, because `:0` allocates it, and on the `:0` Xwayland it stops Steam from signing in
  (`xcb_dri3_pixmap_from_buffer failed`, X error 11).
- The VOP2 driver splits the six windows evenly over the video ports in use, so each panel can show at most three
  planes. Game, Quick Access and mangoapp's layer fill the main panel; a fourth layer would make gamescope composite.

### Linear buffers

Balatro at its main menu, 20 s per case, fps. With Quick Access open the game ran at 28.6 without linear buffers and
34.0 with them (`0012`). With Night mode on and Quick Access open it ran at 20.1 before `0013` (gamescope drew the tint
in its colour pass), 28.6 with `0013` and 33.4 with linear buffers too. Without an overlay, and with Night mode alone,
nothing changed (33 to 35 fps), and a D3D11 test through DXVK-Sarek ran at about 42 fps in every case.

- With linear buffers and Quick Access open, the main panel showed the game on `Smart1` and the menu on `Esmart0`.
  Without them both were composited onto `Smart1`.
- With Night mode on, the main panel's CRTC has a 1024-entry `GAMMA_LUT` that carries the multiplier gamescope computes
  for its own pass. With Night mode off it has none.
- Not checked by eye: the tint as seen on the panel. Each table change waits for the kernel's LUT update, so one frame
  may show untinted.

`gamescopectl screenshot <path> <type>` ignores the type: gamescopectl passes gamescope one argument, so every
such screenshot is the default, the game alone. To capture overlays, set the root property
`GAMESCOPECTRL_DEBUG_REQUEST_SCREENSHOT` to 3 on the first X server; gamescope writes `/tmp/gamescope.png`.

### CPU

gamescope in the Steam session uses 1.5% of one core idle, 6.2% with one 60 fps window on `:1` that is not shown, 7.7%
with it on the second panel, and 10.3% with two 60 fps windows, one on the second panel. Most of the cost is gamescope
handling a 60 fps client at all; showing it on the second panel added 1.5 points.

### Latency

Tap to page flip on the main screen has a median of 16.7 to 19.2 ms and a 90th percentile of 24.7 to 27.5 ms, with and
without an idle second window. With a second window, main-screen touches pass through gamescope's main thread, which
added 0.2 ms; totals did not differ beyond run-to-run spread. gamescope's scheduler, which the patch does not change,
sets the lead between its commit and the page flip. Latency under a continuously drawing client was not measured.

Not tested: the second panel's picture by eye, a finger on either panel, a game that opens a second window,
a window smaller or shaped differently than the panel, a client buffer that only the primary plane can show,
VT switching and suspend. Gamepad, keyboard and mouse input still go only to the main window. Clients that use
core pointer events instead of XInput 2 touches were not tested on the second screen.

`DSI-2` is the top panel: Steam's main output, Balatro, showed there. Which touch panel a finger reaches has not been
checked. Swapping the screens means swapping `-O`, `--secondary-output` and the touch path together.

## Expected limits

- PanVK cannot export or import timeline semaphores on arch 7. gamescope needs that for preemptive upscaling
  and for merging partial window updates. Both should fail with a `vkCreateSemaphore` error in the log.
- It also needs the import for clients that use explicit sync. The DRM backend offers explicit sync only if the
  display driver reports `DRM_CAP_SYNCOBJ`; if the log shows `Using explicit sync`, set the
  `drm_debug_disable_explicit_sync` convar. The nested Wayland backend always offers it.
- ReShade effects can still write null descriptors. Do not use `--reshade-effect`.
