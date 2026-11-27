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

Five tabs along the bottom, switched by touch.

| Page | Shows | Read from |
| --- | --- | --- |
| Status | clock, battery, Wi-Fi name and signal, volume, brightness, game being played | `/sys/class/power_supply`, `/proc/net/wireless` and `nmcli -t -f ACTIVE,SSID dev wifi` (`iwctl` without NetworkManager), `wpctl get-volume`, `/sys/class/backlight`, gamescope's `GAMESCOPE_FOCUSED_APP` root property |
| Playing | library art, name, time since the game's processes started | `appcache/librarycache/<appid>` (art is cut down to 640 px wide on load), `appmanifest_<appid>.acf`, `SteamAppId` in `/proc/*/environ` |
| Perf | CPU load per core and clock, GPU clock, memory, CPU and GPU temperatures, frame rate and frame-time graph | `/proc/stat`, `cpufreq`, GPU devfreq, `/proc/meminfo`, thermal zones, mangoapp's message queue |
| Downloads | Steam downloads and updates with progress | `StateFlags`, `BytesToDownload` and `BytesDownloaded` in `appmanifest_*.acf` (no CDP) |
| Controls | brightness and volume (hold to repeat), mute, screenshot, performance overlay on or off | `/sys/class/backlight/backlight0/brightness`, `wpctl`, `shot.sh` (gamescope's screenshot property, saved to `~/Pictures`), `$XDG_RUNTIME_DIR/mangohud.conf` |

Nothing here changes Steam's settings or signs out. Panfrost reports GPU load only with `profiling=1` set as root, so
the GPU card shows the devfreq clock against its maximum.

The frame rate comes from the mangoapp queue (SysV, key from `ftok("mangoapp", 65)` in `/`, which is -1 here). A blocked
reader takes turns with mangoapp's, so reading takes about half of its messages. The app therefore reads only on the
Perf page and only while the overlay is hidden (`fps.lua`, run as a `luajit` child and killed on leaving the page).
With the overlay on, the page says so.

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

The app draws only when something on the shown page changed and sleeps 50 ms between polls (33 ms while a button is
held). Slow readings run every 5 s, the clock every second, the Perf page every 0.5 s.

## Running it by hand

- `DUODECK_BOTTOM_SHOT=<dir> love /usr/share/duodeck/bottom-screen` renders every page with invented data into `<dir>`
  and quits.
- `DUODECK_BOTTOM_LIVE=<dir>` runs normally and saves each drawn frame as `<dir>/page<N>.png`. It costs a screenshot
  per frame, so it is for looking, not measuring.

## Limits

- The Downloads page was checked only with no download running; the parsing is from Steam's manifest format.
- Touch is delivered as emulated mouse events; multi-touch is not used.
- The glibc `popen` trap: a thread blocked in `fgets` on a `popen` stream stopped the whole app. Commands go through
  `proc.lua` (`posix_spawn` and `read(2)`) instead.
