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

Seven tabs along the bottom, switched by touch.

| Page | Shows | Read from |
| --- | --- | --- |
| Status | the clock and date, Wi-Fi name and signal, battery level and state with the power in watts and a graph of the last five minutes ([Power draw](#power-draw)) | `/sys/class/power_supply`, `/proc/net/wireless` and `nmcli -t -f ACTIVE,SSID dev wifi` (`iwctl` without NetworkManager) |
| Playing | library art, name, time since the game's processes started | `appcache/librarycache/<appid>` (art is cut down to 640 px wide on load), `appmanifest_<appid>.acf`, `SteamAppId` in `/proc/*/environ` |
| Perf | CPU load per core and clock, GPU clock, memory, the CPU and GPU temperatures in their cards, the power draw with the power profile in force, frame rate and frame-time graph | `/proc/stat`, `cpufreq`, GPU devfreq, `/proc/meminfo`, thermal zones, mangoapp's message queue |
| Downloads | Steam downloads and updates with progress | `StateFlags`, `BytesToDownload` and `BytesDownloaded` in `appmanifest_*.acf` (no CDP) |
| Controls | brightness and volume sliders, mute, screenshot, performance overlay on or off ([Controls](#controls)) | `/sys/class/backlight/backlight0/brightness`, `pactl`, `shot.sh` (gamescope's screenshot property, saved to `~/Pictures`), `$XDG_RUNTIME_DIR/mangohud.conf` |
| Trackpads | the bottom screen as the Steam Deck's two trackpads ([Trackpads](#trackpads)) | the bottom touch panel |
| DuoDeck | a scrolling page of DuoDeck's own settings: the power profile and the emulators ([DuoDeck page](#duodeck-page)) | `duodeck-power`, `duodeck-emulators` |

The Status page no longer shows the game being played, the volume or the brightness: Playing has the game with its
art and the time played, and Controls has the two sliders. Nothing here changes Steam's settings or signs out. Panfrost reports GPU load only with `profiling=1` set as root, so
the GPU card shows the devfreq clock against its maximum.

The frame rate comes from the mangoapp queue (SysV, key from `ftok("mangoapp", 65)` in `/`, which is -1 here). A blocked
reader takes turns with mangoapp's, so reading takes about half of its messages. The app therefore reads only on the
Perf page and only while the overlay is hidden (`fps.lua`, run as a `luajit` child and killed on leaving the page).
With the overlay on, the page says so.

While a game has the focus the page keeps a frame rate. It is the average of the newest frames that cover at least
three seconds (at most 60), so a game at one frame per second still reads 1. When no frame has arrived for 2.5 s the
number falls to one frame over the time since the last one, so a game that has stopped drawing reads 0, and the page
says "no new frame for N s". "No frames yet" is shown only when no game has the focus; a game that has not drawn its
first frame shows "waiting for the first frame". (Before, a game below one frame in 2.5 s made the page switch between "0" and "no frames yet": the timeout cleared
the graph each time.)

### Power draw

The battery gauge reports the current and voltage of the battery (`current_avg` and `voltage_avg`). While the device
runs on the battery their product is what the whole device uses, and the Status page shows it in watts, "from the
battery", with a graph of the last five minutes (a reading every 5 s). On a charger it is the power going into the
battery, which says nothing about what the device uses, so the page shows it as "into the battery" in green. A DCP
charger covers the device's own use first, so the draw cannot be measured while the device is charging. The Perf page's power card therefore shows watts only on the battery and "on charger" otherwise.

The frame-time graph is 50 ms tall; a game whose 95th percentile is slower than that makes it 100, 200, 500, 1000 or 2000 ms.

## Controls

- Brightness and volume are sliders: a finger anywhere on the track or the handle sets the value and the slider follows
  that finger until it lifts, also when it leaves the card. Other fingers do not move it. The value shown changes at
  once; the backlight is written at most every 50 ms and the volume set at most every 0.2 s while the finger moves, and
  the last value always when it lifts. Each backlight write runs a udev rule and each volume change a `pactl`.
- `-` and `+` step by 5 % (brightness by 1/20 of its range) when touched and repeat while held, until that finger lifts
  or leaves the button. The other buttons act when the finger lifts on them, so sliding off cancels. A pressed button
  turns white and a pressed switch row lighter, as in Steam.
- Brightness never goes below 5 % of the maximum.
- Volume and mute changes made elsewhere (Steam, the volume keys) show as soon as `pactl subscribe` reports them (well
  under a second on the device): the app reads the default sink on each change. `pactl subscribe` gets `SIGTERM` when
  the app ends, however it ends, and the launcher kills any left over. If it is not running the volume is read every
  10 s on the Controls page. The Status page shows neither value.
- Mute and the performance overlay are switches; the screenshot is a button.

## DuoDeck page

One scrolling page with sections, so more settings can follow (a desktop session is planned). Drag to scroll; a flick
coasts. A finger that moves more than 10 px scrolls and does not press. With a D-pad or keys, up and down move the
focus ring between the buttons and scroll to keep it in view, left and right move within a row, and A or Enter presses.
The focus ring shows only after a key and goes away on touch. The page's code is in `settings.lua` (layout and drawing)
and `dd.lua` (touches, keys and commands).

### Power profile

The RK3568 has no power limit to set (no TDP setting, no RAPL), so a profile caps the highest clock of the CPU and of
the GPU. The governors stay as they are: the CPU runs `performance`, so the cap is its clock, and the GPU devfreq
(`simple_ondemand`) picks any clock up to its cap.

| Profile | CPU up to | GPU up to |
| --- | --- | --- |
| Battery saver | 1104 MHz | 400 MHz |
| Balanced | 1608 MHz | 600 MHz |
| Performance (default, the SoC's full range) | 1992 MHz | 800 MHz |

Balatro's main menu on the RG DS (2026-11-30, one game run, the profile switched between three 30 s windows, 10 s
after each switch, with the bottom app on the Perf page and saving its frames):

| Profile | Balatro, app fps | frame time p95 | GPU clock, mean | CPU load, all cores |
| --- | --- | --- | --- | --- |
| Performance | 32.5 | 40.8 ms | 796 MHz | 72 % |
| Balanced | 28.8 | 45.7 ms | 595 MHz | 75 % |
| Battery saver | 16.9 | 67.7 ms | 398 MHz | 81 % |

Each window is one run. At 66 to 68 C the kernel's thermal governor held the CPU at 1800 MHz under Performance, so the
Performance figure is below the 35 fps of earlier runs without the frame-saving wrapper. The watts of each profile
were not measured: the device sat on its charger at 100 % the whole time, and the gauge then reads the charge going into
the battery (about 0.006 A), not what the device uses. The page shows the watts a profile used once it has run on the
battery with a game (see below).

The table is `/usr/share/duodeck/power-profiles` (`id|name|CPU kHz|GPU Hz|summary|frame rate`); the last column is the
frame rate of Balatro's main menu at that profile, measured on the device.

- A touch on a profile writes its id to `/run/duodeck-power/request` (the directory is `root:steam`, mode 0775, from
  `tmpfiles.d`). `duodeck-power.path` starts `duodeck-power.service` when the file appears; the service,
  `duodeck-power apply`, takes only an id from the list, saves it in `/var/lib/duodeck/power-profile` and writes the caps. The
  app is `steam` and needs no `sudo`. The profile is applied again at boot and stays until changed. The page waits up
  to 3 s for `/run/duodeck-power/active` to show the new profile and says so if it does not.
- `duodeck-power set ID` and `duodeck-power status` do the same from a shell.
- `duodeck-gpu-clock` holds the GPU's lowest clock at its highest while melonDS runs. It now holds it at the highest
  clock the profile allows (`max_freq`, read every 2 s), and a profile change keeps the minimum from ending up above
  the maximum, so the two do not fight.
- Each profile shows the watts it used and the frame rate of the reference scene. The watts are learned by the app: while
  a game runs on the battery, each reading counts towards the average of the profile that is in force (after 20 s
  at that profile), and the averages are kept in the app's save directory. Nothing is shown until a profile has been
  used on the battery with a game running.

### Emulators

One card per emulator, from `duodeck-emulators --json overview`, which the page reads on entering and every 30 s:
the build in use, the rollback build and the newest release (green when it is newer, with its size). `Update to X`
(or `Install X`) starts `duodeck-emulators install <emulator> stable --background`; `Roll back to X` runs
`duodeck-emulators rollback`; the switch sets `config auto_update.<emulator>`; `Check for updates` reads the releases
again (`overview --refresh`). The page does no installing itself.

A running install shows its phase, percentage and elapsed time under the name with a bar and a Cancel button
(`duodeck-emulators cancel`). The page reads `duodeck-emulators --json status` every 3 s while a job runs and finds it
again when you come back, so you can leave the page, also for a source build that takes an hour. A finished job shows a
message and refreshes the overview; a failed one shows its error on the card. RetroArch and DraStic come with DuoDeck and
update with it, so their cards only show the version.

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

How fast it follows a finger, measured on the device with a finger written into the panel's event node at 125 Hz (the
GT911's report rate) for 10 s, two runs each:

| | before (2026-11-27) | now |
| --- | --- | --- |
| touch to Deck report Steam reads (hidraw), median / p95 | 2.9 / 5.4 ms | 2.2 / 6.1-9.3 ms |
| Deck reports while moving | 123/s | 122-123/s |
| touch to the dot drawn, median / p95 | 27 / 52 ms | 8.4-10 / 16-29 ms |
| frames drawn while moving | 18/s | 50-60/s |

The path to Steam was already fast: the helper and InputPlumber pass a touch on within about 2 ms and send every
report the panel makes, so they are unchanged. The drawn dot lagged because the app slept 50 ms between polls; it now
wakes once per frame of the panel while a finger is down, and is idle again when it lifts.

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

The pages follow Steam's gamepad UI (colours, 6 px slider track with a 24 px white handle, Quick Access tab strip,
section titles in bold capitals). The values were read from `steamui/css/sp.css` of the installed client. The switches
are Steam's 38x22 toggle drawn at 56x32: a 15 % white rail that turns blue when on, a white knob as tall as the rail with
a soft shadow, grey rail and knob when disabled.
Steam's own font, Motiva Sans, is stored only inside `clientui/fonts/clientui.uifont`, which cannot be loaded, so `ui.lua`
looks for plain `MotivaSans-Regular/Bold` files under the Steam install (up to 3 MB each) and otherwise uses Liberation
Sans (what Steam's `Helvetica` fallback resolves to), then DejaVu Sans, then LÖVE's built-in font. No Valve font or
image is copied into the repository.

Sounds are Steam's own, played for the same actions as in its Quick Access menu (`steamui/sp.js`):

| Action | Sound (`steamui/sounds/`) |
| --- | --- |
| volume changed (slider lifted, `-`, `+`) | `deck_ui_volume.wav`, after the new volume is set, so it is heard at that volume |
| brightness slider lifted after a change, brightness `-` / `+` | `deck_ui_slider_down.wav` / `deck_ui_slider_up.wav` |
| `-` or `+` at the end of the range | `deck_ui_bumper_end_02.wav` |
| a switch turned on / off | `deck_ui_switch_toggle_on.wav` / `deck_ui_switch_toggle_off.wav` (turning Mute on is silent, since the output is then muted) |
| screenshot | `deck_ui_default_activation.wav` |
| tab changed | `deck_ui_tab_transition_01.wav` |
| power profile or emulator button pressed, Check for updates | `deck_ui_default_activation.wav` |
| the profile already in force pressed | `deck_ui_bumper_end_02.wav` |
| D-pad focus moved on the DuoDeck page | `deck_ui_slider_up.wav` |

As in Steam, a slider plays nothing while it moves, and a sound asked for within 50 ms of the last one is dropped.
`sound.lua` reads the files from the Steam install on first use; without them nothing plays. Nothing plays when the
output is muted or when Steam's "Enable UI sounds" is off (`EnableUISounds` "0" in `localconfig.vdf`, read once a
minute; absent means on, Steam's default). The app drives OpenAL directly rather than `love.audio`, whose mixer thread
wakes every 5 ms for as long as the app runs. The device is opened on the first sound and paused after 3 s without one,
which ends its PipeWire stream activity.

The clock follows the top bar: 12-hour with AM/PM ("8:11 PM", no leading zero) unless Steam's friends setting
`use24hour_clock` is on, in which case it is 24-hour. That setting is protobuf field 21 of the hex `settings` value
near the top of `userdata/<id>/config/localconfig.vdf`; `sys.clock_24h` reads it once a minute and treats an absent field
as off, which is how Steam stores it by default. The time zone is the system's, as in Steam's top bar.

## Cost

RG DS, gamescope 3.17.0-1.7.

| | |
| --- | --- |
| CPU, one core, Status page idle (30 s) | 0.47-0.57 % with 19 wakeups/s of the main thread, against 0.40-0.50 % for the build before the sliders and sounds in the same alternating runs (2026-11-28). Earlier per-page figures (2026-11-27): Playing 0.37 %, Downloads 0.40 %, Controls 0.33 %. |
| CPU, Perf page | 1.0 % at Steam's home screen (no frames); 1.9-2.1 % with Balatro at 35 fps, plus about 0.2 % in the frame reader (2026-11-27) |
| CPU, a finger moving on the Trackpads page | 21-26 % for the app (60 frames a second), 1.0-1.3 % for the helper; with the page open and no finger 0.4-0.6 % |
| Memory | RSS 82-83 MB, PSS 59-61 MB once a sound has played; 12-13 MB RSS and 11 MB PSS of that are OpenAL and PipeWire's client libraries, loaded on the first sound (the build without sounds: RSS 69-71 MB, PSS 48-50 MB). An empty LÖVE window on this device is 74 MB RSS, 37 MB PSS. |
| Sounds | no CPU once the device is paused: 0.43-0.50 % idle after two sounds, the same as before them. The PipeWire stream runs while a sound plays and is idle 3 s later. |
| Balatro at its main menu, overlay off, 60 s runs, three without and three with the app (alternating, 2026-11-27) | app 35.57 fps (35.50-35.60) without, 35.50 (35.50-35.50) with; on screen 34.90 and 35.03 fps; frame-time p95 29.2 and 29.4 ms, p99 30.7 and 31.3 ms |

The difference in frame rate is inside the run-to-run spread, so `BOTTOM_SCREEN=1` is the default.

The Trackpads page against the Status page, Balatro at its main menu, three 60 s runs each, alternating (2026-11-28,
no download or build running). On the Trackpads page a finger moves along the page's tab, which makes the app draw at
the panel rate as a finger on a pad does, without sending anything to the game:

| | Status page, nothing touched | Trackpads page, finger moving |
| --- | --- | --- |
| Balatro, app fps | 34.7, 34.8, 35.0 | 32.8, 32.3, 32.6 |
| Balatro, on screen fps | 34.3, 34.3, 34.2 | 32.7, 31.3, 32.6 |
| Balatro, frame time p95 | 33.4, 33.0, 31.7 ms | 39.2, 39.3, 39.4 ms |
| CPU of one core: app / helper / InputPlumber | 0.6 % / - / 7.5-7.7 % | 22.4-23.2 % / 0.6 % / 8.5-8.7 % |

While a finger moves on a pad Balatro loses about 2.3 fps (7 %); the app's frames take about 35 % of the GPU's fragment
time next to Balatro's. With the page open and no finger on it there was no difference beyond the spread (2026-11-27:
app fps 35.1, 34.9, 35.5 on Status against 35.1, 35.3, 35.5 on Trackpads).

The app draws only when something on the shown page changed and sleeps 50 ms between polls. While a finger holds a
button, drags a slider or rests on a trackpad it wakes once per frame of the panel (60 Hz) instead, so each move is drawn
in the next frame. On the Trackpads page while a game has the focus it draws at most 30 times a second, as the
measurements above were taken at 60. The pads reach Steam at the same rate either way; only the dot on the page follows
the finger less closely. A finger moving along the page's tab (2026-11-29, 10 s each): 26.8 draws/s and 9.9 % of one
core for the app with OpenBlok focused, 51.2 draws/s and 14.4 % with Steam's own UI focused. The cost to a game's
frame rate at 30 draws/s was not measured. Slow readings run every 5 s, the clock every second, the Perf page every 0.5 s.

## Running it by hand

- `DUODECK_BOTTOM_SHOT=<dir> love /usr/share/duodeck/bottom-screen` renders every page with invented data into `<dir>`
  and quits.
- `DUODECK_BOTTOM_LIVE=<dir>` runs normally and saves each drawn frame as `<dir>/page<N>.png`. It costs a screenshot
  per frame, so it is for looking, not measuring.

## Limits

- The physical D-pad does not reach the app: Steam holds it. The focus navigation on the DuoDeck page answers to key
  events, which a keyboard (or a future desktop session) sends; on the device it was tested with touches only.
- The Downloads page was checked only with no download running; the parsing is from Steam's manifest format.
- The app takes touches as LÖVE touch events and follows each finger by its id, so any finger works the tab strip and
  the Controls page, also while another finger is on a trackpad, and only the finger that started a slider drag or
  holds a button moves or releases it. One slider moves at a time.
- While a slider moves, PipeWire gets a new volume at most every 0.2 s, so what is heard trails the finger by up to
  about 0.25 s; the shown value does not.
- One UI sound plays at a time; a new one cuts the last. A change of Steam's "Enable UI sounds" is picked up within a
  minute.
- Trackpads: one finger per pad (a second finger on the same half is ignored); no pressure, so a click is the tap
  gesture and Steam's click-force threshold does not apply; the pads work only while the page is shown, so not while a
  game's own window is on the bottom screen.
- The glibc `popen` trap: a thread blocked in `fgets` on a `popen` stream stopped the whole app. Commands go through
  `proc.lua` (`posix_spawn` and `read(2)`) instead. Its pipes are close-on-exec: otherwise a long-lived command started
  at the same moment by another thread (`pactl subscribe`) inherits the other's pipe and that read never ends.
