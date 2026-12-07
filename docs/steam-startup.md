# Steam start-up time

Time from the start of the Steam session to Steam's home screen on the RG DS (flags
`-gamepadui -steamos3 -steampal -steamdeck`, signed in).

Result: no change to the image.
- A warm start is limited by one CPU thread in Steam's web UI.
- A cold start speeds up only if Steam's files are read ahead of time. At boot that read cannot start early enough to
  pay for itself.

The one rule that matters: never clear the web UI's code cache (`Default/Code Cache/js`) in an updater or a session script. It saves about 11 s.

## Timing

Seconds to the home screen with artwork, 3 runs each: 35.7 to 37.7 when Steam is relaunched inside the running session (warm),
44.2 to 46.3 after a restart with the page cache dropped, which is what a boot looks like (cold). `duodeck-steam` takes
1.3 to 1.5 s before it starts Steam, and none of it is waiting.

The limit is Steam's web UI: from about 9 s on, the renderer's main thread is 60 to 100 % busy. The other cores are not
the limit, the CPU governor already runs at maximum frequency, and neither storage nor network waits show up. A cold
start is 6 to 10 s slower because of random reads from eMMC in the first 19 s.

V8 flags, Chromium flags and a higher priority for Steam gave nothing beyond the run-to-run spread of about 2 s, or were
worse, so none is shipped.

What could still help is all outside our code: less work on that thread (Valve's code: a smaller UI bundle or fewer
popup windows at start), or a warm page cache before the session, which on a boot means starting the read from the
initramfs.

## Start-up movie

Steam's own SteamOS start-up movie is 1920x1200 VP9 at 60 fps, decoded on the CPU while Steam loads. With it, the
home screen comes about 7 s later.

Steam plays a file of the same name from `config/uioverrides/movies` instead. `duodeck-steam` puts one there
according to `STARTUP_MOVIE` in `/etc/duodeck/session.conf`:

| Value | Movie (640x480 VP8, 30 fps, in `/usr/share/duodeck`) |
| --- | --- |
| `duodeck` (default) | The closed shell lands and catches the ball, hops to the centre and opens, and the ball drops into the ring. 4.9 s, with sound. `steam-startup-duodeck.webm` |
| `duodeck-orbit` | The two screens spiral in around the ball and clamp it. 4.6 s, silent. `steam-startup-duodeck-orbit.webm` |
| `duodeck-turn` | The two screens turn to face the camera and click together. 5.3 s, silent. `steam-startup-duodeck-turn.webm` |
| `black` | Half a second of black |
| `steam` | Steam's own movie |

A `steam_os_startup.webm` of your own in that folder is kept. `duodeck-steam` replaces only a file it placed itself,
which it recognises by its content or by the checksum in `.duodeck-movie`.

The movie plays in a Steam window, on the renderer thread that all of Steam's windows share. Two things made it stall:

- `steam-effects` scanned the about 25 000 style rules of every new window, 4-11 s per window, about 38 s per start.
  The movie stood still for 7-15 s, and Steam stops the movie 30 s after its window opens, so it was often cut short.
  What a window finds in a sheet is now kept in `localStorage` and reused ([steam-ui-gpu.md](steam-ui-gpu.md)).
- Steam plays a second, blurred copy under the movie for the sides of screens wider than 16:9. At 4:3 the movie covers
  it, yet it doubled the decoding. `steam-effects` option `moviegutter` hides it, and a hidden video is not decoded.

- At every start Steam runs its Direct3D driver query (`d3ddriverquery64.exe`, for its shader cache) through each
  compatibility tool it did not install, one after another. DuoDeck's tools answer it with a failure, but each answer
  still cost a container of Steam's runtime: 12 containers over about 65 s, from the movie on. The lines
  `duodeck-steam` adds to the runtime's `_v2-entry-point` ([games.md](games.md)) now give the same answer before the
  container, and the 12 queries take 3 s. Three alternating starts each: home screen at 54.3-59.1 s instead of
  57.2-59.3 s, and the slowest movie frame took 65-89 ms instead of 90-127 ms.

- Steam, its web helper and PipeWire raise the priority of some of their threads (the web helper its compositor and
  video threads to nice -1, PipeWire to -11), and every such request failed. `steam-session.service` now sets
  `LimitNICE=-11`. Three starts with both changes: 2-5 movie frames over 50 ms and 10-11 dropped frames, against 3-12
  and 7-37 with the query change alone. Home screen at 55.0-55.5 s. Moving through the home screen with the D-pad, 2
  alternating fresh sessions each: 39.3 frames on screen per s with the limit, 37.8-40.1 without.

- At boot the movie plays about 60-65 s after power-on, and `duodeck-bootlog.timer` wrote the boot log (the whole
  journal, then `sync`) at 60 s, during the movie. It now runs at 3 min. One measured boot each: before, a 1.4 s still
  frame at the movie's start and the home screen 81.6 s after power-on; after, no frame over 92 ms and 79.0 s. The
  still frame began before the boot log did, so one boot each does not credit the timer with all of that.

The CPU stays saturated while the movie plays, since Steam is loading at the same time, so a few frames still come
late (50-130 ms instead of 33 ms). DuoDeck's own processes use little of it: during the movie the bottom-screen app,
`steam-effects`, mangoapp and DuoDeck's services together take under 5 % of one core (InputPlumber and the
kernel's polling of the analog buttons another 6-7 %). What else was measured:

- In 6 of 17 measured starts the movie's first frame stayed for 0.4-1.4 s. The video is ready, but playback starts
  only once the renderer thread takes the "ready" message, and at that moment it is busy with Steam's own work:
  styling each new Steam window (130-260 ms each, for windows of 6-44 elements) and Steam's scripts. Without the
  `steam-effects` options that change Steam's style sheets (`roothas`, `phfocus`) that styling took as long
  (2.5-2.8 s per start either way).
- The Performance profile (1992 MHz CPU, 800 MHz GPU) against Balanced (1608/600), two starts each after a session
  restart: 2-4 frames over 50 ms, slowest 65-73 ms, 5-14 dropped, home screen at 50.6-52.6 s; Balanced in three
  starts 2-8, 86-1144 ms (the still first frame), 10-23 and 53.7-55.0 s.
- gamescope asks for `CAP_SYS_NICE` to run its threads (and Xwayland) at nice -20. Given it, three starts showed no
  gain (2-7 frames over 50 ms, 9-16 dropped, home at 53.8-54.7 s), so DuoDeck does not set it.
