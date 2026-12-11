# Bottom screen companion

A LÖVE 11 app (`rootfs/overlay/usr/share/duodeck/bottom-screen`) runs on the second panel (`DSI-1`) while Steam runs on
`DSI-2`. `duodeck-steam` starts it through `duodeck-bottom-screen`, which restarts it if it dies (pause doubling from 2 s
to 60 s after short runs; gives up after ten in a row). `BOTTOM_SCREEN=0` in `/etc/duodeck/session.conf` turns it off;
it needs `SECOND_SCREEN=1`.

Its window has `WM_CLASS` `DuoDeckCompanion`. gamescope patch 0008 gives that window the second panel and keeps it out
of main-screen focus. A game's own `Secondary` window takes the panel while the game runs. While Steam's menu or Quick
Access is open the app has the panel back
([packages/gamescope/README.md](../packages/gamescope/README.md#companion-window)).

## Pages

Five tabs along the bottom edge, switched by touch. Nothing here changes Steam's settings or signs out.

| Page | Shows |
| --- | --- |
| Home | Wi-Fi, battery and power draw. No game: clock and date. Game: its art, name, time played and four tiles (frame rate, CPU, GPU load, power) that open Performance. [Downloads](#downloads) below |
| Performance | Frame rate, frame time, 1 % low and a frame-time graph; CPU per core, clock, temperature; GPU load, clock, temperature; memory; the [power profile](#power-profile) buttons; the performance overlay switch |
| Controls | Brightness, volume and mute, screenshot (saved to `~/Pictures`), stick calibration ([Controls](#controls)) |
| Trackpads | The bottom screen as the Deck's two trackpads ([Trackpads](#trackpads)) |
| DuoDeck | System and emulator updates, artwork settings ([DuoDeck page](#duodeck-page)) |

A game counts as playing while gamescope's `GAMESCOPE_FOCUSED_APP` names it, and also while Steam's menus or Quick
Access have focus over it. The app follows both root properties with `xprop -spy`.

### Frame rate

gamescope patch 0019 writes every frame's interval and app ID of the focused window into a 256-slot ring,
`$XDG_RUNTIME_DIR/gamescope-frames`. The app maps it read-only (`frames.lua`). It does not depend on the performance
overlay.

- The number is the frames of the last second. 1 % low is the 99th percentile frame time of the last 600 frames, shown
  once there are 100.
- A game that stops drawing reads 0, and the card says for how long.
- The graph shows the last 120 frames with lines at the 60 and 30 fps frame times; its height scales from 50 ms up to
  2000 ms as needed.
- A new game, or more than 5 s without a reading, restarts the numbers.

GPU load is the busiest panfrost engine's time over the reading interval, from `drm-engine-*` in `fdinfo`. Panfrost
counts it only with `profiling` on, which `70-duodeck-gpu-load.rules` sets. A client open in several render fds is read
through one of them, because each read makes the kernel walk the client's buffers.

### Power draw

Watts are the battery's `current_avg` times `voltage_avg`. That is the whole device's draw only on battery. On a charger
it is the charge power, so Performance shows "Plugged in" and Home shows no watts. A full battery on a charger reads a
few mA below zero, so the battery status, not the current's sign, decides.

### Downloads

Home lists up to three downloads, newest progress first (during a game, only the first).

- Steam: app manifests in `steamapps/downloading/` of each library (every 3 s) and all manifests (every 60 s, for queued
  updates). A manifest counts when it has bytes left and is running, paused, queued or partly downloaded. Speed is the
  change in downloaded bytes. Covers games, updates, Proton and runtimes.
- DuoDeck: emulator installs from `duodeck-emulators` job files, with phase and percentage.

## Controls

- **Brightness**: one slider for both screens, or **Separate screens** for a Top and a Bottom slider. Steam's own slider
  and Steam + left stick always change the top screen. While linked, `70-duodeck-backlight.rules` copies the top level to
  the bottom screen; Separate creates `/var/lib/duodeck/display/separate-brightness`, which makes the rule skip the copy.
  The minimum is 1 % (level 16 of 1600), Steam's own lowest.
- **Steam owns the top screen's level while it runs** and ignores a level written to the backlight behind its back. The
  app sends the level to the FIFO `$XDG_RUNTIME_DIR/duodeck-steam-brightness`; `steam-effects`
  (`duodeck_steam_display.py`) applies it with `SteamClient.System.Display.SetBrightness`, which moves Steam's slider and
  saves the level. Without the FIFO (no `steam-effects`) the level goes to the backlight directly, as for the bottom
  screen.
- **Persistence**: `systemd-backlight` saves both levels at shutdown and restores them at boot (after a power cut the last
  clean shutdown's levels return). `duodeck-steam` first runs `duodeck-steam-brightness`, which stores the top level in
  Steam's `DisplayBrightness`, because Steam applies that value at every start. Volume is kept by WirePlumber.
- **First Steam start after boot**: without `/tmp/steam_systemmanager`, Steam's first-start marker, Steam sets the
  backlight to 800 and fades to its saved level. `tmpfiles.d/duodeck-display.conf` creates it at boot, so the level
  `systemd-backlight` restored stays.
- **Sliders** follow the finger that touched them until it lifts. The backlight is written at most every 50 ms and the
  volume every 0.2 s (so what is heard trails the finger by up to 0.25 s); the last value always when it lifts. The
  speaker icon mutes. Volume changes made elsewhere show within a second (`pactl subscribe`; without it, a read every
  10 s). Buttons act when the finger lifts on them, so sliding off cancels.
- **Calibrate sticks** appears only where `/usr/local/bin/duodeck-stick-calibrate` exists (the RG DS).
  - The stick test draws both sticks as InputPlumber reports them after calibration. While it or a calibration is open,
    Steam and games get no gamepad input: the app sets the composite device's `InterceptMode` to 2 over D-Bus (polkit
    allows `steam`) and InputPlumber sends stick axes as `InputEvent` signals (InputPlumber patch `0013`). Leaving the
    test restores the mode; if the app dies, InputPlumber ends the intercept when its bus connection closes (`0014`). An
    amber line says if the intercept is not confirmed within 3 s.
  - Each stick shows its position, the farthest point reached in each of 32 directions and 32 edge marks that turn green at
    98 %; with all green the screen says so. The title reads "Sticks calibrated" when
    `/etc/inputplumber/calibration/adc-joystick` exists.
  - **Calibrate** starts `duodeck-stick-calibrate.service` and draws the raw readings from
    `/run/duodeck-stick-calibrate.json`: let go for 3 s, then roll both sticks around their whole edge for 10 s.
    InputPlumber reloads the result without a restart. A failure shows its reason in amber.

## DuoDeck page

One scrolling page with sections. A finger that moves more than 10 px scrolls and does not press. With a keyboard,
up and down move the focus ring and scroll, left and right move within a row, A or Enter presses. The code is in
`settings.lua` (layout) and `dd.lua` (touches, keys, commands).

### System updates

The DuoDeck card at the top: version, `duodeck-update status` (read every 5 s, every second while busy), the update
buttons and the Pre-releases switch. Buttons write `duodeck-update request VERB` ([updates.md](updates.md)).

### Power profile

The profile buttons are on the Performance page. The RK3568 has no power limit to set, so a profile caps the highest CPU
and GPU clock. Governors stay: CPU `performance`, GPU devfreq `simple_ondemand`.

| Profile | CPU up to | GPU up to |
| --- | --- | --- |
| Battery saver | 1104 MHz | 400 MHz |
| Balanced | 1608 MHz | 600 MHz |
| Performance (default, full range) | 1992 MHz | 800 MHz |

The table is `/usr/share/duodeck/power-profiles` (`id|name|CPU kHz|GPU Hz|summary`).

- A touch writes the id to `/run/duodeck-power/request` (`root:steam`, 0775, from `tmpfiles.d`). `duodeck-power.path`
  starts `duodeck-power.service`, which takes only an id from the list, saves it in `/var/lib/duodeck/power-profile` and
  writes the caps. No `sudo` is needed. The profile is applied again at boot. The page waits up to 3 s for
  `/run/duodeck-power/active` to confirm.
- From a shell: `duodeck-power set ID`, `duodeck-power status`.
- `duodeck-gpu-clock` holds the GPU's lowest clock at the highest the profile allows while melonDS runs.
- Each profile shows its highest CPU and GPU clock in MHz. The watts beside the title are the live draw on battery.

### Emulators

One card per emulator, from `duodeck-emulators --json overview` (read on entering and every 30 s): build in use,
rollback build, newest release.

- `Update to X` / `Install X`: `duodeck-emulators install <emulator> latest --background`.
- `Roll back to X`: `duodeck-emulators rollback`.
- The switch sets `config auto_update.<emulator>`; `Channel` (Eden only) sets `config channel.<emulator>`.
- `Check for updates`: `overview --refresh`.

A running install shows phase, percentage, elapsed time, a bar and Cancel (`duodeck-emulators cancel`). The page polls
`status` every 3 s and finds a running job again when you come back, so a source build can run for an hour in the
background. A failed job shows its error on the card. RetroArch and DraStic update with DuoDeck, so their cards show
only the version. The page installs nothing itself.

### Proton, Direct3D, FEX and GPU drivers

One card per kind of [component](components.md), from `duodeck-components --json overview`; tap it to list its builds.
Install runs `install <kind> <version> --background`, Remove runs `remove`. Progress comes from `jobs`, every 3 s while
an install runs. Builds known to fail on this GPU are left out.

A build newer than an installed one from the same source shows Update. The switch on top of each list does that daily
(`config auto_update.<kind>`). An update is installed next to the old build, and games keep the build they use.

Each installed build is an entry under a Windows game's Properties > Compatibility in Steam, after Steam restarts.

### Artwork from the web

Fields: SteamGridDB API key, ScreenScraper user and password. They show Set or Not set, never the value. Tap a field for
the touch keyboard (a plugged-in keyboard works too); an empty line clears the setting. The value reaches
`duodeck-artwork set <Key>` through a private file, never a command line. `Fetch artwork now` runs
`duodeck-artwork fetch`. See [Artwork from the web](emulators.md#artwork-from-the-web).

## Trackpads

While this page is shown, a finger on the left half of the screen (above the tab strip) is the left trackpad of the Deck
controller InputPlumber presents to Steam, and one on the right half is the right trackpad. Steam Input's trackpad modes
and per-game layouts apply. One finger per pad; both pads at once.

| Gesture | Steam sees |
| --- | --- |
| Finger on a pad | The trackpad touched, at the finger's place inside the drawn square (clamped at its edge) |
| Tap (under 0.2 s, under 12 px) | A 60 ms click with full force |
| Tap, then touch again within 0.3 s | The click held until that finger lifts (drag) |

The panel has no pressure or click, so a click is a gesture. Thresholds are in `padgeom.lua`.

How it works:

- `pads.lua` runs as a `luajit` child only while the page is shown. It reads the bottom panel's event device (from
  `/etc/duodeck/touch-panels`) without grabbing it, so gamescope still sends touches to the app and the tab strip keeps
  working.
- It creates a uinput touchscreen, `DuoDeck Touchpads` (slot 0 left pad, slot 1 right pad, `BTN_0` and `BTN_1` clicks).
  Leaving the page stops it with `SIGTERM`; it lifts both pads and releases any click first.
- Patched InputPlumber ([packages/inputplumber](../packages/inputplumber/README.md)) adds it as a fifth source of the
  composite device and passes the touches to the Deck target's trackpads, so Steam still sees one controller.
- `70-duodeck-touchpads.rules` hides the device from gamescope, which would map it to the main screen.

What a pad does is up to Steam Input, as on a Deck: in Steam's own screens the left pad is a d-pad and the right pad
scrolls; in the Store and web views the right pad is the mouse; in games the per-game layout applies. Not confirmed: the
right pad moving a mouse pointer in a game.

Latency (finger written into the panel's event node at 125 Hz): touch to the Deck report 2.2 ms median (p95 6.1-9.3 ms);
touch to the dot drawn 8.4-10 ms median (p95 16-29 ms).

## Look

The pages follow Steam's gamepad UI, with values read from `steamui/css/sp.css` of the installed client. Steam's font,
Motiva Sans, is stored only inside `clientui.uifont`, which cannot be loaded, so `ui.lua` looks for plain
`MotivaSans-Regular/Bold` files under the Steam install and otherwise uses Liberation Sans, DejaVu Sans, then LÖVE's
font. No Valve font or image is copied into the repository.

Sounds are Steam's own (`steamui/sounds/`), played for the same actions as in its Quick Access menu and read from the
Steam install on first use (nothing plays without them, when muted, or when Steam's "Enable UI sounds" is off). One sound
plays at a time. The app drives OpenAL directly, because `love.audio`'s mixer thread wakes every 5 ms.

The clock is 12-hour unless Steam's `use24hour_clock` is on (protobuf field 21 of the hex `settings` value in
`userdata/<id>/config/localconfig.vdf`, read once a minute). The time zone is the system's.

## Cost

Measured on the RG DS, gamescope 3.17.0-1.18, 60 s per page:

- CPU of one core: about 0.5 % on Home and Controls, 1.9 % on Performance at Steam's home screen (3.1 % with a game at
  60 fps), 21-26 % while a finger moves on Trackpads.
- Memory: RSS 82 MB (PSS 53 MB) before the first sound, 101 MB (70 MB) after.
- A moving finger on Trackpads costs Balatro about 2.3 fps (7 %). Otherwise the app is within the run-to-run spread
  (Balatro's main menu 35.57 fps without it, 35.50 with).

The app draws only when the shown page changed, and once per panel frame (60 Hz; 30 Hz on Trackpads while a game has
focus) while a finger holds a button, drags a slider or rests on a trackpad. Live readings share one timer (0.5 s on
Performance, 1 s on Home during a game), because a redraw costs far more than the readings.

## Running it by hand

- `DUODECK_BOTTOM_SHOT=<dir> love /usr/share/duodeck/bottom-screen` renders every page with invented data into `<dir>`
  and quits.
- `DUODECK_BOTTOM_LIVE=<dir>` runs normally and saves each drawn frame as `<dir>/page<N>.png` (a screenshot per frame:
  for looking, not measuring).

## Limits

- The physical D-pad does not reach the app (Steam holds it). Focus navigation on the DuoDeck page answers to keyboard key
  events; on the device it was tested with touches only.
- The app follows fingers by id: any finger works the tab strip and Controls, also while another is on a trackpad; only
  the finger that started a slider drag or holds a button moves or releases it. One slider moves at a time.
- Trackpads: one finger per pad, no pressure (Steam's click-force threshold does not apply), and only while the page is
  shown, so not while a game's own window is on the bottom screen.
- Commands run through `proc.lua` (`posix_spawn`, `read(2)`), not `popen`: a thread blocked in `fgets` on a `popen`
  stream stopped the whole app.
