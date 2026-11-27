# Steam start-up time

Time from the start of the Steam session to Steam's home screen, measured on the RG DS (Steam client mode flags
`-gamepadui -steamos3 -steampal -steamdeck`, signed in). No change to the
image came out of this work: the warm start is limited by one CPU thread inside Steam's web UI, and the one thing that
helps a cold start (reading Steam's files ahead of time) cannot start early enough at boot to pay for itself.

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

- Our work before Steam is exec'd (`duodeck-steam`: UI scale, `/dev/shm` clean-up, ports sync, Proton settings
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

## Where the time is

The warm start is bound by single-thread speed of the CEF renderer running Steam's UI. What could still help would
be less work in that thread (a smaller or pre-compiled UI bundle, which is Valve's code), or the page cache being
warm before the session starts, which on a boot needs the read to begin in the initramfs or earlier than local-fs
and not compete with the services the session waits for. Neither was tried.
