# Bottom screen companion

A LÖVE 11 app (`rootfs/overlay/usr/share/duodeck/bottom-screen`) shows on the second panel (`DSI-1`) while Steam runs on
`DSI-2`. `duodeck-steam` starts `duodeck-bottom-screen`, which restarts it if it dies (pause doubling from 2 s to 60 s
after short runs, giving up after ten in a row). Turn it off with `BOTTOM_SCREEN=0` in `/etc/duodeck/session.conf`; it
needs `SECOND_SCREEN=1`.

The window's `WM_CLASS` class is `DuoDeckCompanion`. gamescope patch 0008 reads it and gives the window the second panel,
even when nothing else wants it, and keeps it out of main-screen focus. A game's own `Secondary` window takes the
panel and the app gets it back when the game closes. While Steam's menu or Quick Access is open, however it was opened, the
app has the panel and the game's window waits; it returns as soon as the overlay closes, by any route
([packages/gamescope/README.md](../packages/gamescope/README.md#companion-window)).

## Pages

Five tabs along the bottom, switched by touch. Nothing here changes Steam's settings or signs out.

| Page | Shows | Read from |
| --- | --- | --- |
| Home | Wi-Fi, battery and power draw in a status strip. With no game: the clock and date. With a game: its library art, name, time played and four tiles (frame rate, CPU, GPU load, power) that open Performance. Downloads in progress below, both Steam's and DuoDeck emulator installs ([Downloads](#downloads)) | `/sys/class/power_supply`, `/proc/net/wireless`, `nmcli` (`iwctl` without NetworkManager), `appcache/librarycache/<appid>` (art cut down to 640 px wide on load), `appmanifest_<appid>.acf`, `SteamAppId` in `/proc/*/environ` |
| Performance | frame rate, average frame time, 1 % low and a frame-time graph; CPU load per core, clock and temperature; GPU load, clock and temperature; memory; the power profile as three buttons with the watts each one draws; the performance overlay switch | `$XDG_RUNTIME_DIR/gamescope-frames`, `/proc/stat`, `cpufreq`, panfrost `fdinfo`, GPU devfreq, `/proc/meminfo`, thermal zones, `duodeck-power`, `$XDG_RUNTIME_DIR/mangohud.conf` |
| Controls | brightness (one slider, or one per screen), volume with mute, screenshot, stick calibration ([Controls](#controls)) | `/sys/class/backlight`, `pactl`, `shot.sh` (gamescope's screenshot property, saved to `~/Pictures`), `duodeck-stick-calibrate.service` |
| Trackpads | the bottom screen as the Steam Deck's two trackpads ([Trackpads](#trackpads)) | the bottom touch panel |
| DuoDeck | a scrolling page of DuoDeck's own settings: emulators and artwork ([DuoDeck page](#duodeck-page)) | `duodeck-emulators`, `duodeck-artwork` |

A game is the one playing while gamescope's `GAMESCOPE_FOCUSED_APP` names it, and also while Steam's menus or the Quick
Access menu have the focus over it (it is still in `GAMESCOPE_FOCUSABLE_APPS`). The app follows both root properties with
`xprop -spy`.

### Frame rate

gamescope patch 0019 writes the interval of every frame of the focused window, with the frame's app ID, into a 256-slot
ring in `$XDG_RUNTIME_DIR/gamescope-frames`. The app maps it read-only (`frames.lua`) and keeps the frames of the game
that is playing. It reads the ring every 0.25 s on Performance and every second on Home. Nothing depends on the
performance overlay or takes frames from mangoapp.

- The number is the frames of the last second. Average frame time covers the same frames; 1 % low is the 99th percentile
  frame time of the last 600 frames, shown once there are 100.
- When no frame has come for half a second longer than the reading interval, the number falls to one frame over the time
  since the last one, so a game that stopped drawing reads 0, and the card says for how long.
- The graph shows the last 120 frames with lines at the 60 and 30 fps frame times. It is 50 ms tall, or 75, 100, 150,
  250, 500, 1000 or 2000 ms when the 95th percentile frame time needs it (then with one line at half height).
- A new game, or more than 5 s without reading the ring, starts the numbers again.

GPU load is the busiest panfrost engine's time over the reading interval, from `drm-engine-*` in the `fdinfo` of every
process with a render node open. Panfrost counts it only with `profiling` on, which `70-duodeck-gpu-load.rules` sets.
Each read makes the kernel walk the client's buffers, so a client open in several fds (13 clients held 37 render fds at
Steam's home screen) is read through one of them. That fd is kept from read to read; a rescan reads only the render fds
it has not seen before, to learn their clients.

### Power draw

The battery gauge reports the current and voltage of the battery (`current_avg` and `voltage_avg`). While the device runs
on the battery their product is what the whole device uses, and Home and Performance show it in watts. On a charger it is
the power going into the battery, which says nothing about what the device uses (a DCP charger covers the device's own
use first), so Performance shows "Plugged in" instead and Home shows no watts. A full battery on a charger reads a
few mA below zero, so the battery status, not the sign of the current, decides that the device runs on the battery.

### Downloads

Home lists what is downloading, newest progress first, up to three rows (the third says how many more there are). While a
game plays it shows only the first, above the tiles.

- Steam: every 3 s the app reads the app manifests of the IDs in `steamapps/downloading/` of each library plus the ones
  already listed, and every 60 s all app manifests, for queued updates that have no download directory yet. A manifest
  counts when it has bytes to download and is running, paused, queued or partly downloaded (`StateFlags`,
  `BytesToDownload`, `BytesDownloaded`). The speed is the change in downloaded bytes between readings. This covers games,
  updates, Proton and Steam's runtimes; Steam's CDP is not used.
- DuoDeck: running emulator installs from `duodeck-emulators`' job files (`~/.local/share/duodeck/emulators/jobs`), with
  their phase and percentage.

## Controls

- **Brightness** is one slider for both screens. The card's **Separate screens** switch shows a Top and a Bottom slider
  instead. Steam's own slider and Steam + left stick always change the top screen (`backlight0`). While the screens are
  linked, `70-duodeck-backlight.rules` copies every change of the top screen to the bottom one. Separate leaves the file
  `/var/lib/duodeck/display/separate-brightness` (directory from `tmpfiles.d`, owned by `steam`), and the rule skips the
  copy while it exists. Switching back to linked sets the bottom screen to the top screen's level.
- Changes made elsewhere show at once: a thread (`blwatch.lua`) waits in `poll(2)` on both `actual_brightness` files, which
  the backlight core notifies on every change.
- **Steam owns the top screen's level while it runs.** Its slider shows what Steam last set and Steam saves that level,
  and Steam does not follow a level written to the backlight behind its back (its slider then shows the old level, and
  the next touch jumps back; checked over DevTools). So the app sends the top screen's level as "level max" to the FIFO
  `$XDG_RUNTIME_DIR/duodeck-steam-brightness`, which `steam-effects` (`duodeck_steam_display.py`) reads, and sets it with
  Steam's own `SteamClient.System.Display.SetBrightness`. That call is instant, moves Steam's slider, writes the backlight
  (udev copies it to the bottom screen when linked) and saves the level, within one level of the request. The setter
  takes a slider position, not a level; the module converts with Steam's curve (log-linear through 1 %, 29.7 % at 0.5,
  84.1 % at 0.9, 100 %, measured on this panel). Without Steam's page, or without the FIFO (it has a reader only while
  `steam-effects` runs), the level is written to the backlight directly, as it always is for the bottom screen.
- **Persistence.** The backlight levels in `/sys/class/backlight` are the only record of what was set, for both screens
  and in both modes. `systemd-backlight` saves them at shutdown and restores them at boot (a saved 1 % comes back as
  1 %, checked); the flag file above is kept too. Steam sets its saved level (`DisplayBrightness` in `config.vdf`) at
  every start, and the level can change while Steam is down (the restore at boot, a change during a restart), so
  `duodeck-steam` first runs `duodeck-steam-brightness`, which saves the top screen's current level there. The app
  writes nothing at start. Only a clean shutdown saves the levels; after a dead battery or a power cut the levels of
  the last clean one come back. Volume is kept by WirePlumber (`~/.local/state/wireplumber/default-routes`), which
  Steam's start does not change.
- **Start of Steam after boot.** Steam treats its first start after boot as a start from the BIOS unless
  `/tmp/steam_systemmanager` exists: it sets the backlight to 800 whatever it was and fades from there to its saved
  level over about 6 s. `tmpfiles.d/duodeck-display.conf` creates the file, so Steam fades from the level the backlight
  has. Before `systemd-backlight` restores the levels (about 4 s after the kernel console appears, when udev reaches
  the backlight devices) the panels show the kernel's default level, 800 (`default-brightness-level`).
- Sliders: a finger anywhere on the track or the handle sets the value and the slider follows that finger until it lifts,
  also when it leaves the card. Other fingers do not move it. The value shown changes at once; the backlight is written at
  most every 50 ms and the volume set at most every 0.2 s while the finger moves, and the last value always when it lifts.
- Brightness never goes below 1 % of the maximum (level 16 of 1600, 0.7 % duty), Steam's own lowest, so both sliders stop at
  the same level.
- The speaker icon is the mute switch. Volume and mute changes made elsewhere (Steam, the volume keys) show within a
  second: the app reads the default sink whenever `pactl subscribe` reports a change. If that is not running the volume is
  read every 10 s on the Controls page.
- Buttons act when the finger lifts on them, so sliding off cancels.
- **Calibrate sticks** shows only where `/usr/local/bin/duodeck-stick-calibrate` exists (the RG DS). It opens the stick
  test: both sticks drawn live as InputPlumber reports them, after its calibration and filter. While the test or a
  calibration is open, Steam and the game get no input from the gamepad: the app sets the composite device's
  `InterceptMode` to 2 (Always) over D-Bus, which polkit allows the steam user, and InputPlumber then sends every input to
  its D-Bus target only, which emits each stick axis as an `InputEvent` signal (InputPlumber patch `0013`). Leaving the
  test sets the mode back to 0; if the app dies, InputPlumber ends the intercept when the app's bus connection closes
  (`0014`). If the intercept is not confirmed within 3 s, a line in amber says that Steam still gets the controls.
  `sdbus.lua` drives libsystemd's sd-bus through the FFI without blocking: calls are sent and their replies and the
  signals are taken once per frame. Each stick shows its position, kept inside the circle, and percentages; the farthest
  point reached in each of 32 directions as a filled shape; and 32 edge marks that turn green when the stick has reached
  98 % in that direction. With every mark of both sticks green the screen says so. The title reads "Sticks calibrated"
  when `/etc/inputplumber/calibration/adc-joystick` exists and "Sticks not calibrated" when it does not. **Done** or any
  other tab leaves the test. **Calibrate** starts `duodeck-stick-calibrate.service` (polkit lets the steam user start it)
  and draws both sticks live from `/run/duodeck-stick-calibrate.json`, which carries the raw readings: let go for 3 s,
  then roll both sticks slowly around their whole edge for 10 s. When it has saved the result, InputPlumber reloads it
  without a restart, the intercept stays, and the app goes back to the test. A failure shows its reason in amber
  on the same screen.

## DuoDeck page

One scrolling page with sections. Drag to scroll; a flick coasts. A finger that moves more than 10 px scrolls and does not
press. With a D-pad or keys, up and down move the focus ring between the buttons and scroll to keep it in view, left and
right move within a row, and A or Enter presses. The focus ring shows only after a key and goes away on touch. The code is
in `settings.lua` (layout and drawing) and `dd.lua` (touches, keys and commands).

### Power profile

The profile buttons are on the Performance page.

The RK3568 has no power limit to set (no TDP setting, no RAPL), so a profile caps the highest clock of the CPU and of the
GPU. The governors stay as they are: the CPU runs `performance`, so the cap is its clock, and the GPU devfreq
(`simple_ondemand`) picks any clock up to its cap.

| Profile | CPU up to | GPU up to |
| --- | --- | --- |
| Battery saver | 1104 MHz | 400 MHz |
| Balanced | 1608 MHz | 600 MHz |
| Performance (default, the SoC's full range) | 1992 MHz | 800 MHz |

The table is `/usr/share/duodeck/power-profiles` (`id|name|CPU kHz|GPU Hz|summary`).

- A touch on a profile writes its id to `/run/duodeck-power/request` (the directory is `root:steam`, mode 0775, from
  `tmpfiles.d`). `duodeck-power.path` starts `duodeck-power.service` when the file appears; the service,
  `duodeck-power apply`, takes only an id from the list, saves it in `/var/lib/duodeck/power-profile` and writes the caps.
  The app is `steam` and needs no `sudo`. The profile is applied again at boot and stays until changed. The page waits up
  to 3 s for `/run/duodeck-power/active` to show the new profile and says so if it does not.
- `duodeck-power set ID` and `duodeck-power status` do the same from a shell.
- `duodeck-gpu-clock` holds the GPU's lowest clock at its highest while melonDS runs. It holds it at the highest clock the
  profile allows (`max_freq`, read every 2 s), and a profile change keeps the minimum from ending up above the maximum.
- Each profile shows the watts it was seen to draw in games, "4.9 W in games" (`power.lua`). It is a measurement, not a
  limit. While a game runs on the battery, each reading counts towards the
  average of the profile in force (after 20 s at that profile), and the averages are kept in the app's save directory.
  A profile not yet used that way shows "not measured".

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

Three fields: SteamGridDB API key, ScreenScraper user and password. Fields show Set or Not set, never the value, and
"Checking..." (not tappable) until the state is known. The app reads the state once, 5 s after it starts, on a lane of its
own (`duodeck-artwork --json status` takes about 1 s on the RG DS, mostly Python importing its HTTP libraries), reads it
again every 30 s while the page is open and shows a saved change at once. Tap a field to open the touch keyboard; a
plugged-in keyboard also works. Saving an empty line clears the setting. The value reaches `duodeck-artwork set <Key>`
through a private file, never a command line. `Fetch artwork now` runs `duodeck-artwork fetch`. docs/emulators.md, "Artwork
from the web".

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

- `pads.lua` runs as a `luajit` child only while the page is shown. It reads the bottom panel's event
  device (from `/etc/duodeck/touch-panels`) without grabbing it, so gamescope still sends the touches to the app, which
  draws them, and the tab strip keeps working.
- It creates a uinput touchscreen, `DuoDeck Touchpads`: slot 0 is the left pad, slot 1 the right, `BTN_0` and `BTN_1` the
  clicks. The device exists only while the page is shown.
- InputPlumber, patched ([packages/inputplumber](../packages/inputplumber/README.md)), adds it as a fifth source of the
  existing composite device and passes the touches to the Deck target's trackpads. Steam keeps seeing one controller.
- A udev rule (`70-duodeck-touchpads.rules`) hides the device from gamescope, which would otherwise map it to the main
  screen.
- Leaving the page stops the helper with `SIGTERM`; it lifts both pads and releases any click first.

Off the page the bottom screen is a touchscreen for the app.

Latency, with a finger written into the panel's event node at 125 Hz (the GT911's report rate): touch to the Deck report
Steam reads (hidraw) 2.2 ms median, 6.1-9.3 ms p95; touch to the dot drawn 8.4-10 ms median, 16-29 ms p95. The app wakes
once per frame of the panel while a finger is down and is idle again when it lifts.

What a pad does is up to Steam Input, as on a Deck. In Steam's own screens (`basicui_neptune.vdf`) the left pad is a d-pad
that moves the focus when clicked, and the right pad is bound to scrolling, not to the mouse. In the Store and other web
views the layout makes the right pad the mouse and its click the left button. In games the per-game layout applies.

Not confirmed: the right pad moving a mouse pointer. A game whose layout uses the right pad as a mouse is the test.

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

RG DS. BOTTOM_SCREEN=1 is the default because the cost to a game is inside the run-to-run spread: with gamescope
3.17.0-1.7, Balatro's main menu ran at 35.57 fps without the app and 35.50 with it (p95 frame time 29.2 and 29.4 ms).

Measured with gamescope 3.17.0-1.18 over 60 s per page:

- CPU of one core: 0.45 % on Home and 0.4-0.55 % on Controls (20 wakeups per s), 1.9 % on Performance at Steam's home
  screen. With TIS-100 running at 60 fps: 1.6 % on Home, 3.1 % on Performance. 21-26 % while a finger moves on the
  Trackpads page (60 frames a second; 1.0-1.3 % for the helper).
- Memory: RSS 82 MB, PSS 53 MB before the first sound; RSS 101 MB, PSS 70 MB once a sound has played (OpenAL and
  PipeWire's client libraries load on the first sound). An empty LÖVE window on this device is 74 MB RSS, 37 MB PSS.
- While a finger moves on a trackpad, Balatro loses about 2.3 fps (7 %): the app's frames take about 35 % of the GPU's
  fragment time next to the game's. With the page open and no finger there is no difference.

The app draws only when something on the shown page changed and sleeps 50 ms between polls. While a finger holds a button,
drags a slider or rests on a trackpad it wakes once per frame of the panel (60 Hz) instead. On the Trackpads page while a
game has the focus it draws at most 30 times a second; the pads reach Steam at the same rate either way, only the dot on
the page follows the finger less closely. Slow readings run every 5 s and the clock every second. The live readings (frame
times, CPU, GPU, memory, temperatures) share one timer, every 0.5 s on Performance and every second on Home while a game
runs, so they redraw the page once per period: a redraw costs far more than the readings.

## Running it by hand

- `DUODECK_BOTTOM_SHOT=<dir> love /usr/share/duodeck/bottom-screen` renders every page with invented data into `<dir>` and
  quits.
- `DUODECK_BOTTOM_LIVE=<dir>` runs normally and saves each drawn frame as `<dir>/page<N>.png`. It costs a screenshot per
  frame, so it is for looking, not measuring.

## Limits

- The physical D-pad does not reach the app: Steam holds it. The focus navigation on the DuoDeck page answers to key
  events, which a keyboard sends; on the device it was tested with touches only.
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
