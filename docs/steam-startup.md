# Steam start-up time

Time from the start of the Steam session to Steam's home screen on the RG DS (flags
`-gamepadui -steamos3 -steampal -steamdeck`, signed in).

Result: no change to the image.
- A warm start is limited by one CPU thread in Steam's web UI.
- A cold start speeds up only if Steam's files are read ahead of time. At boot that read cannot start early enough to pay for itself.

The one rule that matters: never clear the web UI's code cache (`Default/Code Cache/js`) in an updater or a session script. It saves about 11 s.

## Method

- **Start:** the trigger, either `systemctl restart steam-session` or the session script relaunching Steam after it quits.
- **End:** the first screenshot (taken every 2 s) with more than 10 % bright pixels after Steam logs `System startup time`.
- **Runs:** variants alternate, at least 3 runs each. Runs of one variant spread by about 2 s, so a smaller difference is not a result.

## Phases

Seconds from the trigger, 3 runs each.
- Warm: Steam relaunched inside the running session, so its files are already in the page cache.
- Cold: the session restarted with the page cache dropped, which is what a boot looks like.

| Phase | Warm | Cold |
| --- | --- | --- |
| Steam process starts | 4.6 to 5.5 | 6.5 to 7.5 |
| `steamwebhelper` (CEF) launched | 6.5 to 6.7 | 11.7 to 11.8 |
| "Starting login" (Steam's UI code is running) | 16.8 to 17.5 | 25.8 to 25.9 |
| "SetLoginState: Success" | 23.0 to 24.3 | 32.5 to 33.8 |
| `System startup time` logged | 24.2 to 25.4 | 33.8 to 35.0 |
| Home screen with artwork | 35.7 to 37.7 | 44.2 to 46.3 |

- **Our own work:** `duodeck-steam` takes 1.3 to 1.5 s before it starts Steam, and none of it is waiting. This is the only start-up time in our scripts.
- **The browser and Steam's UI:** from webhelper launch to "Starting login" takes about 10 s warm and 14 s cold. In that time the browser starts and Steam's UI code (about 625 MB of files) is compiled and run.
- **The limit:** from about 9 s on, the renderer's main thread is 60 to 100 % busy. The other cores are not the limit, the CPU governor already runs at maximum frequency, and neither storage nor network waits show up.
- **Warm against cold:** a cold start is 6 to 10 s slower. The difference is random reads from eMMC in the first 19 s.

## What was tried

| Change | Result |
| --- | --- |
| Clearing the code cache before each start | Home at 50 to 56 s against 39 to 44 s with the cache, so keep the cache |
| Reading Steam's start-up files into the page cache as the session starts | No gain: the read delays Steam's own start by as much as it saves |
| The same read, 7 s before the session | About 5.6 s faster, but a boot cannot give it that lead |
| A boot unit doing that read (after local-fs, real reboots) | No gain: it starts only 3.5 s before the session and competes with boot for the storage. Not shipped |
| V8 flags (`--always-sparkplug`, `--min-semi-space-size`, `--no-lazy-feedback-allocation`) | Within the spread, or worse (sparkplug made it about 20 s slower). Not shipped |
| Timer-throttling flags, `-cef-disable-js-logging`, smaller Chromium flags | No effect |
| Higher priority for Steam and the webhelper | 1 to 1.5 s faster on average, within the spread |
| Swap and memory | Swap unused and no memory pressure, so not a factor |

## Where the time goes

A V8 profile of the renderer puts the time here:
- 56 % in `libcef.so` (the V8 and Blink runtime)
- 40 % in `libc`, a third of it under `CreateView` in Steam's UI, which blocks while each popup window is created
- 3.8 % in JavaScript, and garbage collection 1.3 %

What could still help is all outside our code:
- Less work on that thread, which is Valve's code: a smaller UI bundle or fewer popup windows at start.
- A warm page cache before the session, which on a boot means starting the read from the initramfs.

## Start-up movie

Steam's own SteamOS start-up movie is 1920x1200 VP9 at 60 fps, decoded on the CPU while Steam loads. With it, the home screen comes about 7 s later.

Steam plays a file of the same name from `config/uioverrides/movies` instead. `duodeck-steam` puts one there according to `STARTUP_MOVIE` in `/etc/duodeck/session.conf`:

| Value | Movie (640x480 VP8, 30 fps, in `/usr/share/duodeck`) |
| --- | --- |
| `duodeck` (default) | The closed shell lands and catches the ball, hops to the centre and opens, and the ball drops into the ring. 4.9 s, with sound. `steam-startup-duodeck.webm` |
| `duodeck-orbit` | The two screens spiral in around the ball and clamp it. 4.6 s, silent. `steam-startup-duodeck-orbit.webm` |
| `duodeck-turn` | The two screens turn to face the camera and click together. 5.3 s, silent. `steam-startup-duodeck-turn.webm` |
| `black` | Half a second of black |
| `steam` | Steam's own movie |

A `steam_os_startup.webm` of your own in that folder is kept. `duodeck-steam` replaces only a file it placed itself, which it recognises by its content or by the checksum in `.duodeck-movie`. The older `BLACK_STARTUP_MOVIE=0` still selects Steam's own movie.
