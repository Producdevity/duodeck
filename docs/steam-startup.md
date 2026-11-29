# Steam start-up time

Time from the start of the Steam session to Steam's home screen, measured on the RG DS (Steam client mode flags
`-gamepadui -steamos3 -steampal -steamdeck`, signed in). No change to the
image came out of this work: the warm start is limited by one CPU thread inside Steam's web UI, and the one thing that
helps a cold start (reading Steam's files ahead of time) cannot start early enough at boot to pay for itself. A second
round of tests (web UI cache, CPU competition, V8 and CEF flags, a profile of the renderer) found nothing that beats
the run-to-run spread.

## Method

A session start is timed from the trigger (`systemctl restart steam-session`, or Steam quitting and the session
script relaunching it) until the home screen shows its artwork. Markers come from Steam's own logs, "home visible" is
the first screenshot (one every 2 s) with more than 10 % bright pixels after Steam logs `System startup time`.
CPU and per-thread CPU were sampled once a second, uninterruptible sleep every 0.1 s, `perf` on the renderer. Runs
alternate between the variants being compared, at least three each; the spread between runs of one variant is about
2 s, so a difference below that is not a result.

## Phases

Seconds from the trigger. Warm = Steam quit and relaunched inside the running session (files in the page cache).
Cold = session restarted with the page cache dropped (`drop_caches=3`), which is what a boot looks like.

| Phase | Warm (3 runs) | Cold (3 runs) |
| --- | --- | --- |
| Steam process starts (stop of the old one, gamescope, `duodeck-steam`) | 4.6 to 5.5 | 6.5 to 7.5 |
| `steamwebhelper` (CEF) launched | 6.5 to 6.7 | 11.7 to 11.8 |
| "Starting login" (steamui JavaScript loaded and running) | 16.8 to 17.5 | 25.8 to 25.9 |
| "SetLoginState: Success" | 23.0 to 24.3 | 32.5 to 33.8 |
| `System startup time` logged | 24.2 to 25.4 | 33.8 to 35.0 |
| Home screen with artwork | 35.7, 36.1, 37.7 | 46.1, 44.2, 46.3 |

What each part is:

- Our work before Steam is exec'd (`duodeck-steam`: UI scale, `/dev/shm` and minidump clean-up, ports sync, Proton settings
  check) takes about 1.3 to 1.5 s in total, none of it waiting on anything.
- Steam launch to webhelper launch is 1.1 s warm and 5 s cold.
- Webhelper launch to "Starting login" is about 10 s warm and 14 s cold. It is the CEF browser, renderer and GPU
  process starting and the Steam UI bundle (`steamui/*.js`, about 625 MB of files touched in the first 19 s)
  being compiled and run.
- Login is 5.5 to 8 s, then 1 to 1.5 s to `System startup time`, then 10 to 13 s until the library and home
  artwork are drawn.
- The renderer's main thread is 60 to 100 % busy from about 9 s onward (libcef, V8 interpreter and runtime). All
  other threads are mostly idle, the other cores are not the limit, the governor is already `performance` at the
  maximum frequency, and no block I/O wait or network wait shows up in a warm start.
- The 10 s `WaitingForNetwork` login delay older measurements show (44 to 45 s totals) is gone since NetworkManager
  with iwd replaced the earlier network setup.

A cold start is 6 to 10 s slower than a warm one. That difference is random reads from eMMC in the first 19 s.

## What was tried

| Change | Result |
| --- | --- |
| Read the start-up files into the page cache while the session starts (cold, 3 runs each, alternating, two batches) | Home 44.3, 46.9, 47.8 s without vs 48.5, 45.1, 43.1 s with; 49.8, 47.7, 46.1 s without vs 47.2, 49.1, 45.2 s with. No gain: it delays Steam's own start by as much as it saves. |
| Same, started 7 s before the session (cold, 3 runs each, alternating) | Home 45.7, 45.1, 47.1 s without vs 40.3, 39.4, 41.6 s with, a gain of about 5.6 s. Only possible if the read runs before the session starts. |
| A oneshot unit doing that read at boot (`After=local-fs.target`, `WantedBy=sysinit.target`, nice 10), real reboots, alternating, to Steam's `System startup time` | Seconds after power-on: 50, 49, 45 without vs 48, 49, 50, 47 with. No gain. The unit starts at about 8.5 s, the session at about 12 s without it, so the lead is 3.5 s, not 7 s, and the read competes with boot for the same storage and delays the session start by about 4.5 s, which is what it saves later. Not shipped. |
| Also walking the Steam directories first (Steam stats its own files at start, about 4 s with cold directory caches) | This is the second concurrent batch above, no difference from the first. |
| `--js-flags=--always-sparkplug` for the webhelper | Home at 58.2 s in the one run before it was stopped, about 20 s worse. |
| Running the `duodeck-steam` steps in parallel | Not worth doing: they total 1.3 to 1.5 s. |
| CPU governor | Already `performance`. |
| Wiping the web UI's code cache (`Default/Code Cache/js`) before each start, alternating, 3 runs each | Home 43.9, 40.2, 38.6 s with the cache vs 55.9, 49.7, 50.9 s without. The cache is persistent, nothing clears it, and it is worth about 11 s. Keep it (never clear it in an updater or session script). |
| `--js-flags=--min-semi-space-size=16` (and 32) for the webhelper, 6 runs each in blocks of 3 after a priming start (the cache entries depend on V8 flags, so alternating would recompile every time) | Home 41.05 s (16) and 41.1 s (32) vs 42.6 s base, single runs from 37.9 to 46.9 s. A first batch of 4 runs looked like 39.75 vs 42.6 s, the second did not repeat it. The 1.5 s difference is inside the spread. Not shipped. |
| `--js-flags=--no-lazy-feedback-allocation` | 41.7, 38.9, 41.1, 41.8 s vs base 42.7, 40.4, 44.9, 42.5 s. Not clearly different. Not shipped. |
| Timer-throttling flags, `-cef-disable-js-logging`, a bundle of smaller Chromium flags (3 alternating rounds each) | Home 39.9 to 41.3 s, 38.9 to 41.4 s and 40.7 to 43.7 s vs base 40.2 to 46.3 s. No effect. |
| Higher priority for the Steam and webhelper processes (`nice`, 3 alternating rounds) | About 1 to 1.5 s better on average with a 3 to 4 s spread. Not a result. |
| Swap and memory | zram swap unused, memory pressure (PSI) 0 during start. Not a factor. |

## CPU load and profile

The 4 Cortex-A55 cores are about 78 % busy (3.1 cores) between 20 and 40 s: loaded, not saturated. System-wide
`perf` over a start puts the renderer main thread, the other CEF threads' `libcef.so` code and the kernel time of
the same processes at the top. About 8 % of the sampled cycles belong to the measuring tools (screenshots, process
lookups), the same for every variant.

A V8 `--prof` profile of the renderer (run without code cache and with the profiler on, so absolute numbers are
inflated) puts 56 % of ticks in `libcef.so` (V8 and Blink runtime) and 40 % in `libc.so.6`; JavaScript functions are
3.8 % in total and none is above 0.2 %. A third of the `libc` ticks sit under one JavaScript caller, `CreateView`
in the UI bundle, which creates the popup windows (Big Picture, main menu, quick access, toasts) with a call that
blocks the renderer until the browser process has made the window. GC is 1.3 %. The time is in the native runtime and
in waiting for window creation inside Valve's UI code, not in code we control.

## Where the time is

The warm start is bound by single-thread speed of the CEF renderer running Steam's UI. What could still help would
be less work in that thread (a smaller or pre-compiled UI bundle, or fewer popup windows created at start, which is
Valve's code), or the page cache being warm before the session starts, which on a boot needs the read to begin in the
initramfs or earlier than local-fs and not compete with the services the session waits for. The only start-up work in
our own scripts is the 1.3 to 1.5 s before Steam is exec'd.

## Start-up movie

Steam's SteamOS start-up movie is 1920x1200 VP9 at 60 fps, decoded on the CPU while Steam is still loading; with it
the home screen came about 7 s later. Steam plays a file of the same name from `config/uioverrides/movies` instead,
and `duodeck-steam` puts one there according to `STARTUP_MOVIE` in `/etc/duodeck/session.conf`:

| Value | Movie |
| --- | --- |
| `duodeck` (default) | DuoDeck's own, 4.4 s, 640x480 VP8 at 30 fps (`/usr/share/duodeck/steam-startup-duodeck.webm`) |
| `black` | half a second of black |
| `steam` | Steam's own |

A `steam_os_startup.webm` of your own in that folder is kept: `duodeck-steam` only replaces a file it placed itself,
which it recognises by content or by the checksum in `.duodeck-movie` next to it. The older `BLACK_STARTUP_MOVIE=0`
still selects Steam's own movie.
