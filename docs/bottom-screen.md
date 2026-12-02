# Bottom screen companion

A LÖVE 11 app (`rootfs/overlay/usr/share/duodeck/bottom-screen`) shows on the second panel (`DSI-1`) while Steam runs on
`DSI-2`. `duodeck-steam` starts `duodeck-bottom-screen`, which restarts it if it dies (pause doubling from 2 s to 60 s
after short runs, giving up after ten in a row). Turn it off with `BOTTOM_SCREEN=0` in `/etc/duodeck/session.conf`; it
needs `SECOND_SCREEN=1`.

The window's `WM_CLASS` class is `DuoDeckCompanion`. gamescope patch 0008 reads it and gives the window the second panel,
even when nothing else wants it, and keeps it out of main-screen focus. A game's own `Secondary` window still takes the
panel and the app gets it back when the game closes
([packages/gamescope/README.md](../packages/gamescope/README.md#companion-window)).

## Pages

Seven tabs along the bottom, switched by touch. Nothing here changes Steam's settings or signs out.

| Page | Shows | Read from |
| --- | --- | --- |
| Status | the clock and date, Wi-Fi name and signal, battery level and state with the power in watts and a graph of the last five minutes ([Power draw](#power-draw)) | `/sys/class/power_supply`, `/proc/net/wireless` and `nmcli -t -f ACTIVE,SSID dev wifi` (`iwctl` without NetworkManager) |
| Playing | library art, name, time since the game's processes started | `appcache/librarycache/<appid>` (art is cut down to 640 px wide on load), `appmanifest_<appid>.acf`, `SteamAppId` in `/proc/*/environ` |
| Perf | CPU load per core and clock, GPU clock, memory, the CPU and GPU temperatures, the power draw with the power profile in force, frame rate and frame-time graph | `/proc/stat`, `cpufreq`, GPU devfreq, `/proc/meminfo`, thermal zones, mangoapp's message queue |
| Downloads | Steam downloads and updates with progress | `StateFlags`, `BytesToDownload` and `BytesDownloaded` in `appmanifest_*.acf` (no CDP) |
| Controls | brightness and volume sliders, mute, screenshot, performance overlay on or off ([Controls](#controls)) | `/sys/class/backlight/backlight0/brightness`, `pactl`, `shot.sh` (gamescope's screenshot property, saved to `~/Pictures`), `$XDG_RUNTIME_DIR/mangohud.conf` |
| Trackpads | the bottom screen as the Steam Deck's two trackpads ([Trackpads](#trackpads)) | the bottom touch panel |
| DuoDeck | a scrolling page of DuoDeck's own settings: the power profile and the emulators ([DuoDeck page](#duodeck-page)) | `duodeck-power`, `duodeck-emulators` |

Panfrost reports GPU load only with `profiling=1` set as root, so the GPU card shows the devfreq clock against its
maximum.

The frame rate comes from the mangoapp queue (SysV, key from `ftok("mangoapp", 65)` in `/`, which is -1 here). A blocked
reader takes turns with mangoapp's, so reading takes about half of its messages. The app therefore reads only on the Perf
page and only while the overlay is hidden (`fps.lua`, run as a `luajit` child and killed on leaving the page). With the
overlay on, the page says so.

While a game has the focus the page shows the average of the newest frames that cover at least three seconds (at most
60), so a game at one frame per second still reads 1. When no frame has arrived for 2.5 s the number falls to one frame
over the time since the last one, so a game that has stopped drawing reads 0, and the page says "no new frame for N s".
"No frames yet" is shown only when no game has the focus; a game that has not drawn its first frame shows "waiting for
the first frame". The frame-time graph is 50 ms tall; a game whose 95th percentile is slower than that makes it 100, 200,
500, 1000 or 2000 ms.

### Power draw

The battery gauge reports the current and voltage of the battery (`current_avg` and `voltage_avg`). While the device runs
on the battery their product is what the whole device uses, and the Status page shows it in watts, "from the battery",
with a graph of the last five minutes (a reading every 5 s). On a charger it is the power going into the battery, which
says nothing about what the device uses (a DCP charger covers the device's own use first), so the page shows it as "into
the battery" in green. The Perf page's power card shows watts only on the battery and "on charger" otherwise.

## Controls

- Brightness and volume are sliders: a finger anywhere on the track or the handle sets the value and the slider follows
  that finger until it lifts, also when it leaves the card. Other fingers do not move it. The value shown changes at once;
  the backlight is written at most every 50 ms and the volume set at most every 0.2 s while the finger moves, and the
  last value always when it lifts.
- `-` and `+` step by 5 % (brightness by 1/20 of its range) when touched and repeat while held, until that finger lifts or
  leaves the button. The other buttons act when the finger lifts on them, so sliding off cancels.
- Brightness never goes below 5 % of the maximum.
- Volume and mute changes made elsewhere (Steam, the volume keys) show within a second: the app reads the default sink
  whenever `pactl subscribe` reports a change. If that is not running the volume is read every 10 s on the Controls page.
- Mute and the performance overlay are switches; the screenshot is a button.

## DuoDeck page

One scrolling page with sections. Drag to scroll; a flick coasts. A finger that moves more than 10 px scrolls and does not
press. With a D-pad or keys, up and down move the focus ring between the buttons and scroll to keep it in view, left and
right move within a row, and A or Enter presses. The focus ring shows only after a key and goes away on touch. The code is
in `settings.lua` (layout and drawing) and `dd.lua` (touches, keys and commands).

### Power profile

The RK3568 has no power limit to set (no TDP setting, no RAPL), so a profile caps the highest clock of the CPU and of the
GPU. The governors stay as they are: the CPU runs `performance`, so the cap is its clock, and the GPU devfreq
(`simple_ondemand`) picks any clock up to its cap.

| Profile | CPU up to | GPU up to |
| --- | --- | --- |
| Battery saver | 1104 MHz | 400 MHz |
| Balanced | 1608 MHz | 600 MHz |
| Performance (default, the SoC's full range) | 1992 MHz | 800 MHz |

The table is `/usr/share/duodeck/power-profiles` (`id|name|CPU kHz|GPU Hz|summary`). The page shows no frame rate: it
depends on the game.

- A touch on a profile writes its id to `/run/duodeck-power/request` (the directory is `root:steam`, mode 0775, from
  `tmpfiles.d`). `duodeck-power.path` starts `duodeck-power.service` when the file appears; the service,
  `duodeck-power apply`, takes only an id from the list, saves it in `/var/lib/duodeck/power-profile` and writes the caps.
  The app is `steam` and needs no `sudo`. The profile is applied again at boot and stays until changed. The page waits up
  to 3 s for `/run/duodeck-power/active` to show the new profile and says so if it does not.
- `duodeck-power set ID` and `duodeck-power status` do the same from a shell.
- `duodeck-gpu-clock` holds the GPU's lowest clock at its highest while melonDS runs. It holds it at the highest clock the
  profile allows (`max_freq`, read every 2 s), and a profile change keeps the minimum from ending up above the maximum.
- Each profile shows the watts it used. The app learns them: while a game runs on the battery, each reading counts towards
  the average of the profile in force (after 20 s at that profile), and the averages are kept in the app's save directory.
  Nothing is shown until a profile has been used on the battery with a game running.

### Emulators

One card per emulator, from `duodeck-emulators --json overview`, which the page reads on entering and every 30 s:
the build in use, the rollback build and the newest release (green when it is newer, with its size). `Update to X`
(or `Install X`) starts `duodeck-emulators install <emulator> latest --background`; `Roll back to X` runs
`duodeck-emulators rollback`; the switch sets `config auto_update.<emulator>`; an emulator with a nightly channel
(Eden) has a `Channel` button that switches `config channel.<emulator>` between stable and nightly; `Check for updates`
reads the releases again (`overview --refresh`). The page does no installing itself.

A running install shows its phase, percentage and elapsed time under the name with a bar and a Cancel button
(`duodeck-emulators cancel`). The page reads `duodeck-emulators --json status` every 3 s while a job runs and finds it
again when you come back, so you can leave the page, also for a source build that takes an hour. A finished job shows a
message and refreshes the overview; a failed one shows its error on the card. RetroArch and DraStic come with DuoDeck and
update with it, so their cards only show the version.

### Artwork from the web

Three fields (SteamGridDB API key, ScreenScraper user and password) show `Set` or `Not set` from
`duodeck-artwork --json status`, which the page reads on entering and every 30 s; the values are never shown on the page.
Tapping one opens a full-page touch keyboard (letters, shift, a symbols layer, Delete with repeat, Clear, Save, Cancel;
secrets are dots with a Show button). A key acts when the finger lifts on it. A plugged-in keyboard types into the same
line, Return saves and Escape cancels. Save writes the value through `duodeck-artwork set <Key>`, which reads it from a
file in the app's save directory (mode 600, removed at once) so it is never in a command line. `Fetch artwork now` runs
`duodeck-artwork fetch`. docs/emulators.md, "Artwork from the web".

## Trackpads

The page draws two square pads. While it is shown, a finger that lands on the left half of the screen (above the tab strip)
is the left trackpad of the Steam Deck controller that InputPlumber presents to Steam, and one on the right half is the
right trackpad. Steam gets them as the Deck's own trackpads, so Steam Input's trackpad modes (mouse, joystick, scroll
wheel, radial and touch menus, buttons) and the per-game layouts apply. One finger per pad; both pads at once.

| Gesture | Steam sees |
| --- | --- |
| Finger on a pad | the trackpad touched, at the finger's place inside the drawn square (full range; outside the square it stays at the edge) |
| Tap: lifted within 0.2 s, moved less than 12 px | a click of that trackpad, 60 ms long, with full force |
| Tap, then touch the same pad again within 0.3 s | the click held until that finger lifts (drag) |

The touch panel has no pressure or click of its own, so a click has to be a gesture. The thresholds are in `padgeom.lua`.

How it works:

- `pads.lua` runs as a `luajit` child only while the page is shown, like the frame reader. It reads the bottom panel's event
  device (from `/etc/duodeck/touch-panels`) without grabbing it, so gamescope still sends the touches to the app, which
  draws them, and the tab strip keeps working.
- It creates a uinput touchscreen, `DuoDeck Touchpads`: slot 0 is the left pad, slot 1 the right, `BTN_0` and `BTN_1` the
  clicks. The device exists only while the page is shown.
- InputPlumber, patched ([packages/inputplumber](../packages/inputplumber/README.md)), adds it as a fifth source of the
  existing composite device and passes the touches to the Deck target's trackpads. Steam keeps seeing one controller.
- A udev rule (`70-duodeck-touchpads.rules`) hides the device from gamescope, which would otherwise map it to the main
  screen.
- Leaving the page stops the helper with `SIGTERM`; it lifts both pads and releases any click first.

Off the page the bottom screen is a touchscreen for the app as before.

Latency, with a finger written into the panel's event node at 125 Hz (the GT911's report rate): touch to the Deck report
Steam reads (hidraw) 2.2 ms median, 6.1-9.3 ms p95, 122-123 reports per s; touch to the dot drawn 8.4-10 ms median, 16-29
ms p95, 50-60 frames drawn per s while moving. The app wakes once per frame of the panel while a finger is down and is idle
again when it lifts.

What a pad does is up to Steam Input, as on a Deck. In Steam's own screens (`basicui_neptune.vdf`) the left pad is a d-pad
that moves the focus when clicked, and the right pad is bound to scrolling, not to the mouse. In the Store and other web
views the layout makes the right pad the mouse and its click the left button. In games the per-game layout applies.

Checked with touches written into the panel's event node: opening the tab adds `DuoDeck Touchpads` as the composite
device's fifth source and leaving it removes the source and leaves no helper behind; the Deck report carries the two pads
independently over the full range (the left square's top left corner gives X -32767, Y +32767); a tap gives the click bit
with force 32767 for about 60 ms, and a tap on the left pad's lower edge on Steam's home moved the focus down a row. Not
confirmed: the right pad moving a mouse pointer (neither X display got pointer motion in the Store, though screenshots
leave out the cursor); a game whose layout uses the right pad as a mouse is the test.

## Look

The pages follow Steam's gamepad UI (colours, 6 px slider track with a 24 px white handle, Quick Access tab strip, section
titles in bold capitals), with values read from `steamui/css/sp.css` of the installed client. The switches are Steam's
38x22 toggle drawn at 56x32. Steam's own font, Motiva Sans, is stored only inside `clientui/fonts/clientui.uifont`, which
cannot be loaded, so `ui.lua` looks for plain `MotivaSans-Regular/Bold` files under the Steam install (up to 3 MB each) and
otherwise uses Liberation Sans (what Steam's `Helvetica` fallback resolves to), then DejaVu Sans, then LÖVE's built-in
font. No Valve font or image is copied into the repository.

Sounds are Steam's own (`steamui/sounds/`), played for the same actions as in its Quick Access menu: volume changes
(`deck_ui_volume.wav`, after the new volume is set), brightness (`deck_ui_slider_down.wav` and `deck_ui_slider_up.wav`),
the end of a range (`deck_ui_bumper_end_02.wav`), switches (`deck_ui_switch_toggle_on.wav` and `..._off.wav`), screenshot
and buttons (`deck_ui_default_activation.wav`), tab changes (`deck_ui_tab_transition_01.wav`) and D-pad focus moves on the
DuoDeck page (`deck_ui_slider_up.wav`). As in Steam, a slider plays nothing while it moves, and a sound asked for within 50
ms of the last one is dropped. `sound.lua` reads the files from the Steam install on first use; without them nothing plays.
Nothing plays when the output is muted or when Steam's "Enable UI sounds" is off (`EnableUISounds` "0" in
`localconfig.vdf`, read once a minute). The app drives OpenAL directly rather than `love.audio`, whose mixer thread wakes
every 5 ms for as long as the app runs. The device is opened on the first sound and paused after 3 s without one, which
ends its PipeWire stream activity.

The clock follows the top bar: 12-hour with AM/PM unless Steam's friends setting `use24hour_clock` is on. That setting is
protobuf field 21 of the hex `settings` value near the top of `userdata/<id>/config/localconfig.vdf`; `sys.clock_24h`
reads it once a minute and treats an absent field as off. The time zone is the system's.

## Cost

RG DS, gamescope 3.17.0-1.7. BOTTOM_SCREEN=1 is the default because the cost to a game is inside the run-to-run spread:
Balatro's main menu runs at 35.57 fps without the app and 35.50 with it (p95 frame time 29.2 and 29.4 ms).

- CPU of one core: 0.47-0.57 % on the Status page idle (19 wakeups per s), 1.0 % on the Perf page at Steam's home screen
  and 1.9-2.1 % with a game at 35 fps, 21-26 % while a finger moves on the Trackpads page (60 frames a second; 1.0-1.3 % for
  the helper).
- Memory: RSS 82-83 MB, PSS 59-61 MB once a sound has played (12-13 MB RSS of that is OpenAL and PipeWire's client
  libraries, loaded on the first sound). An empty LÖVE window on this device is 74 MB RSS, 37 MB PSS.
- While a finger moves on a trackpad, Balatro loses about 2.3 fps (7 %): the app's frames take about 35 % of the GPU's
  fragment time next to the game's (34.7-35.0 fps with the Status page, 32.3-32.8 with a finger moving; p95 frame time
  31.7-33.4 ms against 39.2-39.4 ms). With the page open and no finger there is no difference.

The app draws only when something on the shown page changed and sleeps 50 ms between polls. While a finger holds a button,
drags a slider or rests on a trackpad it wakes once per frame of the panel (60 Hz) instead. On the Trackpads page while a
game has the focus it draws at most 30 times a second; the pads reach Steam at the same rate either way, only the dot on
the page follows the finger less closely. Slow readings run every 5 s, the clock every second, the Perf page every 0.5 s.

## Running it by hand

- `DUODECK_BOTTOM_SHOT=<dir> love /usr/share/duodeck/bottom-screen` renders every page with invented data into `<dir>` and
  quits.
- `DUODECK_BOTTOM_LIVE=<dir>` runs normally and saves each drawn frame as `<dir>/page<N>.png`. It costs a screenshot per
  frame, so it is for looking, not measuring.

## Limits

- The physical D-pad does not reach the app: Steam holds it. The focus navigation on the DuoDeck page answers to key
  events, which a keyboard sends; on the device it was tested with touches only.
- The Downloads page was checked only with no download running; the parsing is from Steam's manifest format.
- The app follows each finger by its id, so any finger works the tab strip and the Controls page, also while another
  finger is on a trackpad, and only the finger that started a slider drag or holds a button moves or releases it. One
  slider moves at a time.
- While a slider moves, PipeWire gets a new volume at most every 0.2 s, so what is heard trails the finger by up to about
  0.25 s; the shown value does not.
- One UI sound plays at a time; a new one cuts the last.
- Trackpads: one finger per pad (a second finger on the same half is ignored); no pressure, so a click is the tap gesture
  and Steam's click-force threshold does not apply; the pads work only while the page is shown, so not while a game's own
  window is on the bottom screen.
- Commands run through `proc.lua` (`posix_spawn` and `read(2)`), not `popen`: a thread blocked in `fgets` on a `popen`
  stream stopped the whole app. Its pipes are close-on-exec so a long-lived command started by another thread
  (`pactl subscribe`) does not inherit them.
