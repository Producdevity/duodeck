# Bottom screen companion

A LÖVE 11 app (`rootfs/overlay/usr/share/duodeck/bottom-screen`) shows on the second panel (`DSI-1`) while Steam runs
on `DSI-2`. `duodeck-steam` starts `duodeck-bottom-screen`, which restarts it if it dies (pause doubling from 2 s to
60 s after short runs, giving up after ten in a row). Turn it off with `BOTTOM_SCREEN=0` in `/etc/duodeck/session.conf`;
it needs `SECOND_SCREEN=1`.

The window's `WM_CLASS` class is `DuoDeckCompanion`. gamescope patch 0008 reads it and gives the window the second
panel, even when nothing else wants it, and keeps it out of main-screen focus. A game's own `Secondary` window still
takes the panel and the app gets it back when the game closes
([packages/gamescope/README.md](../packages/gamescope/README.md#companion-window)).

## Pages

Six tabs along the bottom, switched by touch.

| Page | Shows | Read from |
| --- | --- | --- |
| Status | clock, battery, Wi-Fi name and signal, volume, brightness, game being played | `/sys/class/power_supply`, `/proc/net/wireless` and `nmcli -t -f ACTIVE,SSID dev wifi` (`iwctl` without NetworkManager), `wpctl get-volume`, `/sys/class/backlight`, gamescope's `GAMESCOPE_FOCUSED_APP` root property |
| Playing | library art, name, time since the game's processes started | `appcache/librarycache/<appid>` (art is cut down to 640 px wide on load), `appmanifest_<appid>.acf`, `SteamAppId` in `/proc/*/environ` |
| Perf | CPU load per core and clock, GPU clock, memory, CPU and GPU temperatures, frame rate and frame-time graph | `/proc/stat`, `cpufreq`, GPU devfreq, `/proc/meminfo`, thermal zones, mangoapp's message queue |
| Downloads | Steam downloads and updates with progress | `StateFlags`, `BytesToDownload` and `BytesDownloaded` in `appmanifest_*.acf` (no CDP) |
| Controls | brightness and volume (hold to repeat), mute, screenshot, performance overlay on or off | `/sys/class/backlight/backlight0/brightness`, `wpctl`, `shot.sh` (gamescope's screenshot property, saved to `~/Pictures`), `$XDG_RUNTIME_DIR/mangohud.conf` |
| Trackpads | the bottom screen as the Steam Deck's two trackpads ([Trackpads](#trackpads)) | the bottom touch panel |

Nothing here changes Steam's settings or signs out. Panfrost reports GPU load only with `profiling=1` set as root, so
the GPU card shows the devfreq clock against its maximum.

The frame rate comes from the mangoapp queue (SysV, key from `ftok("mangoapp", 65)` in `/`, which is -1 here). A blocked
reader takes turns with mangoapp's, so reading takes about half of its messages. The app therefore reads only on the
Perf page and only while the overlay is hidden (`fps.lua`, run as a `luajit` child and killed on leaving the page).
With the overlay on, the page says so.

## Trackpads

The page draws two square pads. While it is shown, a finger that lands on the left half of the screen (above the tab
strip) is the left trackpad of the Steam Deck controller that InputPlumber presents to Steam, and one on the right half
is the right trackpad. Steam gets them as the Deck's own trackpads, so Steam Input's trackpad modes (mouse, joystick,
scroll wheel, radial and touch menus, buttons) and the per-game layouts apply to them. One finger per pad; both pads at
once.

| Gesture | Steam sees |
| --- | --- |
| Finger on a pad | the trackpad touched, at the finger's place inside the drawn square (full range; outside the square it stays at the edge) |
| Tap: lifted within 0.2 s, moved less than 12 px | a click of that trackpad, 60 ms long, with full force |
| Tap, then touch the same pad again within 0.3 s | the click held until that finger lifts (drag) |

The touch panel has no pressure or click of its own, so a click has to be a gesture. The thresholds are in
`padgeom.lua`.

How it works:

- `pads.lua` runs as a `luajit` child only while the page is shown, like the frame reader. It reads the bottom panel's
  event device (from `/etc/duodeck/touch-panels`) without grabbing it, so gamescope still sends the touches to the app,
  which draws them, and the tab strip keeps working.
- It creates a uinput touchscreen, `DuoDeck Touchpads`: slot 0 is the left pad, slot 1 the right, `BTN_0` and `BTN_1`
  the clicks. The device exists only while the page is shown.
- InputPlumber, patched ([packages/inputplumber](../packages/inputplumber/README.md)), adds it as a fifth source of the
  existing composite device and passes the touches to the Deck target's trackpads. Steam keeps seeing one controller.
- A udev rule (`70-duodeck-touchpads.rules`) hides the device from gamescope, which would otherwise map it to the main
  screen.
- Leaving the page stops the helper with `SIGTERM`; it lifts both pads and releases any click first.

Off the page the bottom screen is a touchscreen for the app as before.

What a pad does is up to Steam Input, as on a Deck. In Steam's own screens (`basicui_neptune.vdf`) the left pad is a
d-pad that moves the focus when clicked, and the right pad is bound to scrolling, not to the mouse. In the Store and
other web views the layout makes the right pad the mouse and its click the left button. In games the per-game layout
applies.

Tested on the RG DS with touches written into the panel's event node (2026-11-27):

- Opening the tab starts the helper, InputPlumber lists `DuoDeck Touchpads` as the composite device's fifth source and
  keeps its one target (`gamepad0`); leaving the tab removes the source and leaves no helper behind.
- The Deck report Steam reads (hidraw) carries the two pads independently, both touched at once, over the full range:
  the left square's top left corner gives X -32767, Y +32767, its centre about 0, 0.
- A tap gives the pad's click bit with force 32767 for about 60 ms, also for repeated taps on the same spot. A tap on
  the left pad's lower edge on Steam's home moved the focus down a row, so Steam takes the pad, its position and its
  click.
- Not confirmed: the right pad moving a mouse pointer. In the Store, with the right pad touched and moving, neither X
  display (`:0`, `:1`) got pointer motion and no cursor showed in screenshots, which leave out the cursor anyway. Steam
  may move its pointer in a way these checks do not see; a game whose layout uses the right pad as a mouse is the test.

## Look

The pages follow Steam's gamepad UI (colours, 6 px slider track with a 24 px white handle, 56x32 toggle, Quick Access
tab strip, section titles in bold capitals). The values were read from `steamui/css/sp.css` of the installed client.
Steam's own font, Motiva Sans, is stored only inside `clientui/fonts/clientui.uifont`, which cannot be loaded, so `ui.lua`
looks for plain `MotivaSans-Regular/Bold` files under the Steam install (up to 3 MB each) and otherwise uses Liberation
Sans (what Steam's `Helvetica` fallback resolves to), then DejaVu Sans, then LÖVE's built-in font. No Valve font or
image is copied into the repository.

The clock follows the top bar: 12-hour with AM/PM ("8:11 PM", no leading zero) unless Steam's friends setting
`use24hour_clock` is on, in which case it is 24-hour. That setting is protobuf field 21 of the hex `settings` value
near the top of `userdata/<id>/config/localconfig.vdf`; `sys.clock_24h` reads it once a minute and treats an absent field
as off, which is how Steam stores it by default. The time zone is the system's, as in Steam's top bar.

## Cost

RG DS, gamescope 3.17.0-1.7, 2026-11-27.

| | |
| --- | --- |
| CPU, one core, each page idle (30 s) | Status 0.37 %, Playing 0.37 %, Downloads 0.40 %, Controls 0.33 % |
| CPU, Perf page | 1.0 % at Steam's home screen (no frames); 1.9-2.1 % with Balatro at 35 fps, plus about 0.2 % in the frame reader |
| Memory | RSS 78-83 MB (PSS 46 MB, private 40 MB); an empty LÖVE window on this device is 74 MB RSS, 37 MB PSS, 29 MB private. With Balatro running the kernel swapped 9 MB of it out (RSS 65-66 MB). |
| Balatro at its main menu, overlay off, 60 s runs, three without and three with the app (alternating) | app 35.57 fps (35.50-35.60) without, 35.50 (35.50-35.50) with; on screen 34.90 and 35.03 fps; frame-time p95 29.2 and 29.4 ms, p99 30.7 and 31.3 ms |

The difference in frame rate is inside the run-to-run spread, so `BOTTOM_SCREEN=1` is the default.

The Trackpads page, measured the same way on 2026-11-27 (InputPlumber 0.85.0-1.1), three 60 s runs on the Status page
and three on the Trackpads page, alternating, nothing touching the pads:

| | Status page | Trackpads page |
| --- | --- | --- |
| Balatro, app fps | 35.1, 34.9, 35.5 | 35.1, 35.3, 35.5 |
| Balatro, on screen fps | 34.7, 34.8, 34.7 | 34.6, 34.5, 35.0 |
| Balatro, frame time p95 | 31.1, 31.9, 29.6 ms | 30.9, 30.4, 30.1 ms |
| CPU of one core: helper / app / InputPlumber | - / 0.4-0.5 % / 9.8-10.3 % | 0.0 % / 0.4 % / 10.7-11.2 % |

No frame-rate difference beyond the spread. InputPlumber spends about 0.8 % of a core more while the extra source is
attached.

The app draws only when something on the shown page changed and sleeps 50 ms between polls (33 ms while a button is
held). Slow readings run every 5 s, the clock every second, the Perf page every 0.5 s.

## Running it by hand

- `DUODECK_BOTTOM_SHOT=<dir> love /usr/share/duodeck/bottom-screen` renders every page with invented data into `<dir>`
  and quits.
- `DUODECK_BOTTOM_LIVE=<dir>` runs normally and saves each drawn frame as `<dir>/page<N>.png`. It costs a screenshot
  per frame, so it is for looking, not measuring.

## Limits

- The Downloads page was checked only with no download running; the parsing is from Steam's manifest format.
- The app takes touches as LÖVE touch events, so any finger works the tab strip and the Controls page, also while
  another finger is on a trackpad. A held Controls button repeats until any finger lifts.
- Trackpads: one finger per pad (a second finger on the same half is ignored); no pressure, so a click is the tap
  gesture and Steam's click-force threshold does not apply; the pads work only while the page is shown, so not while a
  game's own window is on the bottom screen.
- The glibc `popen` trap: a thread blocked in `fgets` on a `popen` stream stopped the whole app. Commands go through
  `proc.lua` (`posix_spawn` and `read(2)`) instead.
