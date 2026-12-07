# Steam start-up time

Measured on the RG DS, from the start of the Steam session to Steam's home screen (flags
`-gamepadui -steamos3 -steampal -steamdeck`, signed in):

- Warm (Steam relaunched in the running session): 35.7-37.7 s.
- Cold (after a restart with the page cache dropped, like a boot): 44.2-46.3 s. `duodeck-steam` itself takes 1.3-1.5 s
  before it starts Steam.
- At boot, the home screen shows about 79 s after power-on.

A warm start is limited by one CPU thread: from about 9 s on, the renderer's main thread of Steam's web UI is 60-100 %
busy while the other cores, storage and network are not the limit. A cold start is 6-10 s slower from random eMMC reads
in the first 19 s. V8 and Chromium flags and a higher priority for Steam gave nothing beyond the run-to-run spread
(about 2 s). What could still help is outside DuoDeck: less work on that thread (Valve's UI bundle) or a warm page cache
read from the initramfs.

Never clear the web UI's code cache (`Default/Code Cache/js`) in an updater or session script: it saves about 11 s.

## Start-up movie

Steam's own SteamOS movie is 1920x1200 VP9 at 60 fps decoded on the CPU while Steam loads; it delays the home screen by
about 7 s. Steam plays a file of the same name from `config/uioverrides/movies` instead, and `duodeck-steam` puts one
there according to `STARTUP_MOVIE` in `/etc/duodeck/session.conf`:

| Value | Movie (640x480 VP8, 30 fps, in `/usr/share/duodeck`) |
| --- | --- |
| `duodeck` (default) | The closed shell lands, catches the ball, hops to the centre and opens, and the ball drops into the ring. 4.9 s, with sound |
| `duodeck-orbit` | The two screens spiral in around the ball and clamp it. 4.6 s, silent |
| `duodeck-turn` | The two screens turn to face the camera and click together. 5.3 s, silent |
| `black` | Half a second of black |
| `steam` | Steam's own movie |

A `steam_os_startup.webm` of your own in that folder is kept: `duodeck-steam` replaces only a file it placed itself,
recognised by its content or the checksum in `.duodeck-movie`.

The movie plays in a Steam window on the renderer thread that all Steam windows share. What kept it from stalling:

- `steam-effects` caches the style-rule scan of each sheet in `localStorage`
  ([steam-ui-gpu.md](steam-ui-gpu.md)); scanning every new window had frozen the movie for 7-15 s, and Steam stops the
  movie 30 s after its window opens.
- `moviegutter` hides the blurred second copy Steam plays under the movie (a hidden video is not decoded).
- Steam runs its Direct3D driver query (`d3ddriverquery64.exe`) through each compatibility tool it did not install, and
  each answer cost a runtime container (12 containers over about 65 s). `duodeck-steam` adds lines to the runtime's
  `_v2-entry-point` that answer before the container; the 12 queries take 3 s.
- Steam and PipeWire raise some thread priorities (web helper to nice -1, PipeWire to -11) and every request failed;
  `steam-session.service` sets `LimitNICE=-11`. Over three starts, 2-5 movie frames took over 50 ms.
- `duodeck-bootlog.timer` writes the boot log (the whole journal, then `sync`) at 3 min, not 60 s, because at 60 s it ran
  during the movie (a 1.4 s still frame at its start, home screen 81.6 s after power-on against 79.0 s).

A few frames still come late (50-130 ms instead of 33 ms) because the CPU is saturated while Steam loads. DuoDeck's own
processes take under 5 % of one core during the movie. In 6 of 17 starts the movie's first frame stayed 0.4-1.4 s,
because the renderer thread is busy styling new Steam windows when playback should start.

After a session restart the Performance profile (the default) reaches the home screen in 50.6-52.6 s against 53.7-55.0 s
on Balanced. `CAP_SYS_NICE` for gamescope's threads showed no gain, so it is not set.
