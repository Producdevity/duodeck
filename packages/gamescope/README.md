# gamescope for PanVK on Mali-G52

Arch's gamescope 3.17.0 with sixteen patches. The first six are for the RG DS GPU (Bifrost v7, Mesa 26.3 PanVK);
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

## Tested in Docker (lavapipe 26.3.1, not PanVK)

A build with patches `0001` and `0002` ran `vkcube` on the headless backend with the validation layer, once with
`robustness2` visible and once with it hidden. The two screenshots were byte-identical. A local test shim hid the
extension and, in both runs, faked dma-buf export, which Docker's VM cannot do. Both runs also aborted on exit.

With dummy images the only extra validation messages are `06415`, `12397` and `01948`, all from the NV12 dummy
view. gamescope's texture code creates every sampled NV12 view like this. `01948` takes the place of `09506`,
which the `nullDescriptor` path reports for the same YCbCr slot. The remaining messages appear in both runs.

This did not cover video (NV12) layers, HDR or custom LUTs, dma-buf sharing or KMS.

## Tested on the RG DS

Rendering was first checked with package 3.17.0-1.2 on DuoDeck (Arch Linux ARM, kernel 7.2.11-duodeck,
Mesa 26.3.1), DRM backend, 640x480 at 60 Hz on `DSI-2`. Pictures were checked with captures of the display's
primary plane while the client was paused. The capture tool reads the live buffer slowly, so a capture of a moving picture mixes several frames.

- PanVK creates the device with the dummy images, and patch `0002` moves from `card1` to the display on `card0`.
- `vkcube` and fullscreen `glxgears` render correctly through Xwayland.
- `gamescopectl screenshot` works.
- Without `0003`, frames were presented at about 58 fps but the panel stayed black.
- gamescope compiles its shader variants in a background thread. Until they are cached this keeps one CPU core
  busy for minutes (about 190 s in one run with a partly filled cache), then about 2 s on later starts.

Problems seen:

- With 1.2, gamescope sometimes aborted on exit (`wlr_session_destroy: Assertion ... failed`) after libseat read
  an unexpected reply from seatd. Earlier runs without `0005` also had two exits that hung until a timeout (one while
  another test was loading the CPU). In a test that started gamescope with `glxgears` for 6 s and then let it
  exit, 1.2 aborted in 2 of 10 runs. With `0005`, 40 of 40 runs of 1.4 exited cleanly. One earlier run with the
  validation layer segfaulted on exit; that case was not retested.
- Killing a PanVK client while it renders can log a GPU page fault in the client's own address space (usually a
  read of `VA 0x000000000A001240`, `JOB_BUS_FAULT`). The cause is PanVK in Mesa 26.3.1: on this GPU its submits
  list only some of the buffers a job uses. The kernel releases a dead process's buffers before it stops its jobs,
  and keeps only the listed ones mapped. Measured with `vkcube` under gamescope with forced composition, 40 kills
  per run: 6 and 8 faults unchanged; 7, now on other unlisted buffers, with the usual one added to each submit;
  none with every buffer added. No GPU reset or job timeout was logged. DuoDeck does not patch Mesa for this.
- The device hard-rebooted once during a 1.4 test that forced composition and killed clients with `SIGKILL`.
  Ten `glxgears` kills passed; the reboot came during the `vkcube` round that followed. No kernel log of it
  survived, the cause is not known and the test was not repeated.
- gamescope does not offer explicit sync. The display driver reports no syncobj support, and on this kernel the
  Panfrost node reports syncobjs but no timeline syncobjs, which the Wayland protocol needs. Upstream Linux
  (7.4-rc4 source, read 2026-11-26) declares the same in both drivers, so a newer kernel alone does not add it.

Not tested: games, buttons and sticks, video (NV12) layers, HDR, scaling filters and audio capture.

## Frame rate

Package 3.17.0-1.4, cached shaders, no other load. The blank overlay layer was switched on and off inside one
gamescope session. "Off" is the package default. The GPU governor was `simple_ondemand` (200 to 800 MHz).

| 640x480 client | Layer on (1.2 behaviour) | Layer off |
| --- | --- | --- |
| `glxgears`, fullscreen | 20 to 23 fps, GPU mostly 600 MHz | 60 fps, GPU 200 MHz |
| `vkcube` (startup included) | 20.9 fps | 59.8 fps |
| `glxgears`, 300x300 window scaled to 480x480 | not measured | 60 fps, GPU 200 MHz |

- With the layer off, the game's AFBC buffer is on the `Cluster1` display plane. The display scales it, and
  gamescope used no measurable GPU time in the fullscreen run. This was read from the kernel's display state: the
  capture tool cannot read AFBC. In the Steam session the user saw Balatro on the panel, which this mode shows
  whenever no Steam overlay is open (2026-11-26).
- With the layer on, gamescope composites. It needed a median 18.8 ms per frame at 600 MHz, longer than one
  16.7 ms refresh, and a frame then reached the screen only every third refresh. At 800 MHz it was usually every
  second or third.
- Composition by itself is fast enough: with the layer off and composition forced, or with a mouse pointer on
  screen (which also forces it), `glxgears` held 60 fps with the GPU at 800 MHz. The first seconds after the
  pointer appeared dipped to 52 fps under `simple_ondemand`. Expect lower rates whenever a second full-screen
  layer is up, such as the Steam overlay; the overlay itself was not tested.
- Without gamescope, Panfrost GL on KMS is far faster than this (`glmark2-es2-drm`: 1974 fps in `build`, 292 fps
  in `desktop` blur). The CPU stayed at 1992 MHz and nothing was thermally throttled in the gamescope runs.

Cost of composition with fullscreen `glxgears`. Draw time is the median gamescope reports with `vblank_debug`:

| Mode | GPU at 800 MHz | GPU under `simple_ondemand` |
| --- | --- | --- |
| direct scanout | 0.46 ms, 60 fps | 0.52 ms, 60 fps, 200 MHz |
| one layer composited | 8.55 ms, 60 fps | 8.27 ms, 60 fps, 800 MHz |
| two layers composited | 16.77 ms, 22 to 30 fps | 18.94 ms, 20 to 21 fps, 600 MHz |

In these runs gamescope used about 10% of one CPU core at 60 fps, so GPU time is the limit. The second layer in the
last row is the transparent one, and it added about as much time as the first.

## Touch

Checked with package 3.17.0-1.4 by writing events into the two touch devices. No finger touched a screen.

- In passthrough mode (`--default-touch-mode 4`), an XInput 2 client received correct coordinates, both in a
  fullscreen window and in a scaled 300x300 window. A client that only handles core X11 events received nothing
  unless `--xwayland-force-touch-pointer-emulation` was added. In left-click mode (1) it received clicks.
- Without `--secondary-touch`, gamescope maps both touch panels to the main screen. If the second screen is not
  used, a udev rule that sets `LIBINPUT_IGNORE_DEVICE=1` on its panel stops this.
- With `DSI-2` as the main screen, the second panel is `platform-fe5e0000.i2c`. This comes from ROCKNIX's touch
  mapping and has not been checked by finger on DuoDeck.

Steam writes the touch mode for the focused game into the root property `STEAM_TOUCH_CLICK_MODE`. For a game with a
gamepad layout it writes 5 (disabled), and gamescope dropped every touch: DREDGE's Unity error dialog could not be
closed by a tap. Checked with package 3.17.0-1.10 by writing taps into the main touch device, while Steam had set 5:

| Mode used instead of 5 | Tap on the dialog's button |
| --- | --- |
| 5 (stock, `gamescopectl touch_click_mode 5`) | ignored, dialog stayed |
| 1, left click (`gamescopectl`) | closed it |
| 4, passthrough (`gamescopectl`) | closed it |
| `GAME_TOUCH_MODE=1` in `session.conf`, no manual change, 2 launches | closed it both times |

`session.conf` uses 1, the mode Steam itself sets for mouse layouts, because passthrough gives nothing to a game that
only reads core X11 events (see above). Modes Steam sets other than 5 are kept.

With mode 1 a tap reached DREDGE as a left click, but its title menu (Unity, about 5 fps there) ignored it: the
pointer moved and the button went down in the same instant, and the menu acts only on the item hovered in an earlier
frame. A hover first, then a tap, worked. `0014` holds the press for `touch_click_frames` frames of the focused window
(`gamescopectl touch_click_frames <n>`), DREDGE under `DUODECK_D3D11=sarek`, one fresh tap each (2026-11-30):

| `touch_click_frames`, longest wait | Tap |
| --- | --- |
| 0 (stock behaviour) | ignored: Credits, 2 of 2 (0.08 s and 0.5 s presses) |
| 2, 700 ms | ignored: Credits |
| 4, 700 ms | Back in Settings opened the menu; Credits got the hover but not the click |
| 6, 700 ms | opened Settings |
| 4, 2 s (default) | opened Credits; Unity's error dialog still closes with a tap (WineD3D path) |

DREDGE's "Begin" and "Skip" prompts are hold actions; a tap is not meant to work there.

## Second screen

Both panels are on one display controller, and gamescope is its master. A dual-screen program opens both windows
on gamescope's own X server, so gamescope has to put the second one on the second panel:

| Option | Result (3.17.0 source) |
| --- | --- |
| Lease the second connector to another compositor or app | gamescope offers no DRM leases. The other program would also have to copy the window out of gamescope. |
| A nested compositor or capture tool | Same copy, plus its own handling of touch. |
| gamescope's own multiple outputs | The DRM backend drives one connector. Only the Wayland and OpenVR backends create one per window. |
| Patch the DRM backend (`0007`) | Used. The window's buffer goes to the panel without a copy. |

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
| Main screen | A companion never takes part in main-screen focus, with or without a second output. It cannot cover Steam or a game. |
| Touch | As for any window on the second display: touches on that panel go to the window, so a companion gets them only while it has the display, and no companion receives touches meant for the main screen. |

The log line `window 0x... 'title' (companion) goes to the second display` shows when a companion takes the panel.

Tested with package 3.17.0-1.7 in the Steam session on the RG DS (`SECOND_SCREEN=1`, the bottom-screen app):

| Check | Result |
| --- | --- |
| Companion alone | `window 0x... 'DuoDeck Bottom' (companion) goes to the second display`; `video_port0` (`DSI-1`) scanned out the app's buffer on `Cluster0`, Steam kept `Cluster1` on `video_port1`. The window's `WM_CLASS` read `"love", "DuoDeckCompanion"` on Steam's server `:0`. |
| Main screen | Steam stayed focused (`GAMESCOPE_FOCUSED_APP` 769) and a screenshot of the main screen showed the home page with nothing of the app on it. |
| Touch | Taps injected into the `DSI-1` touch device (`fe5e0000.i2c`) switched the app's pages and pressed its buttons; brightness and volume changed and were put back. |
| Game window | `twowin` (a game-like client with a main and a `Secondary` window) on the game's server: the `Secondary` window took `DSI-1` (`Cluster0` buffer changed, no `(companion)` in the log line); 12 s later, when it exited, the companion took the panel back. The main window did not change Steam's focus or the main screen's plane. |
| Restart | `steam-session` restarted twice with the app running; it came back each time. |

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

Azahar's two windows (a 3DS game, package 3.17.0-1.7, 2026-11-29, three 20 s runs): the main window on `Cluster1`,
the bottom one on `Cluster0`, and gamescope's own GPU time 0.00% in every run. The GPU load is Azahar's: vertex-tiler
56-60% and fragment 25-30% at 800 MHz, 40-52 fps. Planes cannot make it cheaper.

### Tested

Package 3.17.0-1.5 on the RG DS, DuoDeck, `DSI-2` as the main screen, GL clients through Xwayland and `vkcube`
through gamescope's Vulkan layer. Plane use was read from the kernel's display state. Touches were written into
the event devices.

| Check | Result |
| --- | --- |
| Two 640x480 GL windows | both about 60 fps, both on a `Cluster` plane |
| `vkcube` on the second screen, GL window on the main one | `vkcube` 900 frames in 15.0 s including startup, main window 60 fps |
| gamescope CPU with two GL windows | about 10% of one core; 9% without the option |
| Taps on each panel, and one finger on each at once | reached the right window at the sent coordinates, motion included |
| Window renamed to `Secondary` while running | moved to the second panel |
| Second window closed | panel went black; touches there were ignored |
| Exit | clean; the console came back on both panels |
| Connector name that does not exist | one error in the log, gamescope ran normally |

In the Steam session (`-e`, two Xwayland servers), at Steam's sign-in screen, with 1.5 the same two-window
client on `:1`, the server Steam gives to games, put its `Secondary` window on the second panel while Steam kept
the main screen, both on direct scanout at 59 to 60 fps. Second-panel taps and a drag arrived at the sent
coordinates, and a main-panel tap reached Steam's page at the same position with and without the second window.

Which windows move, package 1.6. "Moved" was read from the planes on `DSI-1`:

| Test windows | Where | Result |
| --- | --- | --- |
| Two of one process, one `Secondary` | Steam session, `:1` | moved; a second-panel tap reached it |
| The second one renamed to `Secondary` after 3 s | Steam session, `:1` | moved |
| One, titled `Secondary` | Steam session, `:1` | stayed; panel black |
| Two of one process, one `Secondary` | Steam session, `:0` | stayed; panel black |
| Two of one process, one `Secondary` | without Steam | moved, 60 fps |
| One, titled `Secondary` | without Steam | stayed on the main screen, direct scanout, 60 fps |

Steam's own windows at the sign-in screen (1.5): one visible top-level window, `Steam Big Picture Mode` on `:0`,
and none on `:1`. No title matched and nothing moved. Tapping a text field focused it without showing a keyboard.

After sign-in, package 1.6, no game installed. Controller presses and touches were written into the event devices.
In every state checked, `DSI-1`'s plane kept showing the same black framebuffer and `:1` had no visible window.

| Steam screen | X windows on `:0` | Touch on the main panel |
| --- | --- | --- |
| Home, library | the 640x480 Big Picture window | a swipe scrolled the library |
| Main menu | plus a 132x481 window inside it | a tap opened the library, and later Home |
| Quick access menu | plus a 470x437 window inside it | a tap changed its tab |
| Search with the on-screen keyboard | the Big Picture window only; the keyboard is drawn in it | a tap opened it; a letter and Backspace typed |

A second-panel tap and swipe in the library, and a tap there on the keyboard's position of that letter, changed
nothing. Notifications were not tested: nothing raised one.

In a game, package 1.6: Balatro (Proton 11 ARM64) at its main menu, Steam's buttons written into the event devices.
The quick access menu and the Steam menu were drawn over the game on the main panel, and the game came back when
each closed. A tap on the quick access menu's notifications icon opened that tab. `DSI-1` kept its black
framebuffer. While an overlay is open the main panel is composited (`Smart1`, XR24 linear) instead of scanned out
(`Cluster1`, AFBC), and the game dropped from 34.8 to 20.0 fps.

Where the time goes, measured on the same menu with Panfrost's per-process GPU counters (15 to 20 s each, GPU at
800 MHz, 2026-11-26). Busy is the share of wall time the engine ran that process's jobs; jobs overlap.

| Case | Game fps | Balatro fragment busy | gamescope compute busy | Main panel |
| --- | --- | --- | --- | --- |
| No overlay | 35.0 | 97% | 0 | `Cluster1`, the game's buffer |
| Quick access menu open | 20.0 | 56% | 35% | `Smart1`, composited |
| Same, colour management off | 28.9 | 98% | 22% | `Smart1`, composited |

- Without an overlay gamescope uses no GPU time. The game is limited by its own fragment shading (its vertex work
  is 1%). Its only 640x480 render target is its canvas, so it does not render above the panel's size.
- A smaller game resolution is the cheap fix, because the display scales for free. With Steam's per-game
  resolution set to 480x360 (`SteamClient.Apps.SetAppResolutionOverride`), Balatro's window was 480x360 and ran at
  57.8 fps (median frame 16.5 ms, was 27.9). Its buffer still went straight to `Cluster1` and gamescope used no
  GPU. The picture is softer. Panfrost's `PAN_MESA_DEBUG=nocrc` changed nothing (35.3 fps). These runs used the
  user's Balatro settings (CRT 100, bloom 2). With the game's defaults (CRT 70, bloom 1), native arm64 LÖVE held
  60 fps at 640x480, against 36 fps with the user's settings, so most of the cost is those effects.
- With the overlay, gamescope's composite and the game share the one GPU core, and the game waits for it: every
  frame took 50 ms (three refreshes).
- Colour management off means the root property `GAMESCOPE_COLOR_MANAGEMENT_DISABLE` set to 1 on the first X
  server. gamescope then composites without its shaper and 3D LUTs. Full captures with it on and off were
  identical in every pixel, because the LUTs are an identity on this SDR panel. Scanout never applies them here:
  the display planes have no colour properties. Steam did not set the property; `duodeck-steam` sets it at start.
- The menu gets no hardware plane of its own because both buffers are compressed. Steam's X server (`:0`)
  allocates the menu's 640x480 buffer as AFBC, like the game's. On the RK3568 only the `Cluster` planes show
  AFBC; `Esmart0`, `Esmart1` and the `Smart` planes take linear buffers only. `Cluster0` is leased to `DSI-1`, so
  the main panel has a single AFBC plane. With `GAMESCOPE_LIFTOFF_CACHE_DISABLE=1` and `log_liftoff` at `debug`,
  libliftoff put the menu on `Cluster1`, found no plane left for the game, and gamescope composited both. Neither
  layer was ever placed on `Smart1`, `Esmart0` or `Esmart1`, while gamescope's own linear composite passed on
  `Smart1` and `Esmart0`. With KMS debug on, the kernel logged no rejected test commit.
- Uncompressed buffers for Steam alone do not get there with Mesa settings. `PAN_MESA_DEBUG=noafbc` on Steam's web
  helper left the menu buffer AFBC (28.5 fps with the menu open, as before), because `:0` allocates it. The same
  setting on the `:0` Xwayland, alone or together with the web helper, stopped Steam from signing in: Mesa logged
  `xcb_dri3_pixmap_from_buffer failed` (X error 11) for buffers Steam still made compressed.
- The VOP2 driver splits the six windows evenly over the video ports in use, so each panel can show at most three
  planes. Game, menu and a cursor or notification would already fill the main panel.

The quick access menu covers the game: the 450 px to its left are opaque black, not the game. That black is in
Steam's overlay buffer. In a headless gamescope on the same device, a half-transparent test overlay blended
correctly over a test game. Steam ran with CEF on the CPU (`CEF_GPU=0`); whether that causes the black is not tested.

### Linear buffers

A test build of the 1.11 sources (`0012`, `0013`), Balatro at its main menu, 20 s per case, 2026-11-30. With
1.10, `duodeck-steam` turned colour management on while Night mode was on, so gamescope could draw the tint.

| Case | 1.10 | 1.11 | 1.11, linear buffers |
| --- | --- | --- | --- |
| No overlay | 33.5 | 33.3 | 33.1 |
| Night mode | 34.6 | 34.2 | 34.6 |
| Night mode, Quick Access open | 20.1 | 28.6 | 33.4 |
| Quick Access open | 28.6 | 28.4 | 34.0 |
| D3D11 test through DXVK-Sarek, 2 runs | 42.4, 42.9 | 42.4, 42.8 | 41.9, 42.2 |

- With linear buffers and Quick Access open, the main panel showed the game on `Smart1` and the menu on `Esmart0`.
  Without them both were composited onto `Smart1`. In an earlier A/B with
  `PANVK_DEBUG=wsi_no_afbc` instead of `0012`, gamescope's GPU time fell from 21 % to 0 and moving through Quick
  Access over the game went from 21-23 to 25 fps.
- With Night mode on (amount 0.5, with the hue and saturation Steam had set) the main panel's CRTC had a 1024-entry
  `GAMMA_LUT` ending at (65535, 47376, 34406), the multiplier gamescope computes for its own pass. With Night mode off
  it had none. The kernel logged no display messages, and Balatro's saves were unchanged.
- The D3D11 test ran about 1 % slower on average with linear buffers; its steady rate (42.6, 43.1) matched.
- Not checked by eye: the tint as seen on the panel. Each table change waits for the kernel's LUT update, so one
  frame may show untinted.

`gamescopectl screenshot <path> <type>` ignores the type: gamescopectl passes gamescope one argument, so every
such screenshot is the default, the game alone. To capture overlays, set the root property
`GAMESCOPECTRL_DEBUG_REQUEST_SCREENSHOT` to 3 on the first X server; gamescope writes `/tmp/gamescope.png`.

### CPU

gamescope in the Steam session at the sign-in screen, package 1.5, one 20 s sample per case, percent of one core,
other work on the device (load about 4):

| Test clients added | gamescope CPU |
| --- | --- |
| None | 1.5% (before and after) |
| Two idle windows, one on the second panel | 1.4% |
| One 60 fps window on `:1`, not shown | 6.2% |
| One 60 fps window, on the second panel | 7.7% |
| Two 60 fps windows, one on the second panel | 10.3% |

Most of the cost is gamescope handling a 60 fps client at all. Showing it on the second panel added 1.5 points.
Each new frame there takes a test commit (about 0.1 ms) and a real one (about 0.07 ms); caching the test would
save at most about 0.6% of one core while that panel animates, so it was left as it is. In a `perf` profile of the
second-panel case, at least 45% of samples were in the kernel and about 30% in gamescope's own binary. The binary
is stripped, so its share was not broken down by function. An earlier reading of 4% rising to 12% was the last
case against a different starting point.

### Latency

Tap to page flip on the main screen, package 1.5 without Steam, 80 injected taps per run at random times, a client
that draws only when tapped. Commits and flips were logged with an `LD_PRELOAD` library.

| Run | Input to client, median | Tap to flip, median / 90th percentile / maximum |
| --- | --- | --- |
| No second window | 0.71 and 0.69 ms | 16.7 / 26.4 / 29.5 ms and 19.2 / 27.5 / 31.1 ms |
| Idle second window | 0.91 and 0.91 ms | 18.6 / 25.1 / 30.9 ms and 17.6 / 24.7 / 31.7 ms |

With a second window, main-screen touches pass through gamescope's main thread, which added 0.2 ms. Totals did not
differ beyond run-to-run spread. In another run with its timers logged, gamescope committed a median 0.24 ms after
its last timer wake-up. The time from commit to page flip fell steadily, from 16.1 ms at the first tap to 4.3 ms
by the 81st. gamescope's scheduler, which the patch does not change, sets that lead. In its source it keeps a
rolling maximum of recent draw times that decays as later frames flip, and this test's screen flips only on taps.
What raised the lead was not measured, nor was latency under a continuously drawing client.

Not tested: the second panel's picture by eye, a finger on either panel, a game that opens a second window,
a window smaller or shaped differently than the panel, a client buffer that only the primary plane can show,
VT switching and suspend. Gamepad, keyboard and mouse input still go only to the main window. Clients that use
core pointer events instead of XInput 2 touches were not tested on the second screen.

`DSI-2` is the top panel: the user saw Steam's main output, Balatro, there (2026-11-26). Which touch panel a
finger reaches has not been checked. Swapping the screens means swapping `-O`, `--secondary-output` and the touch
path together.

## Expected limits

- PanVK cannot export or import timeline semaphores on arch 7. gamescope needs that for preemptive upscaling
  and for merging partial window updates. Both should fail with a `vkCreateSemaphore` error in the log.
- It also needs the import for clients that use explicit sync. The DRM backend offers explicit sync only if the
  display driver reports `DRM_CAP_SYNCOBJ`; if the log shows `Using explicit sync`, set the
  `drm_debug_disable_explicit_sync` convar. The nested Wayland backend always offers it.
- ReShade effects can still write null descriptors. Do not use `--reshade-effect`.
