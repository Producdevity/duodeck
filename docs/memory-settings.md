# Memory settings

The RG DS has 3 GB of RAM, shared with the GPU. Swap is zram only.

| Setting | Value |
| --- | --- |
| zram size | twice RAM (5.8 GB), `lzo-rle` for live swapping |
| zram recompression | `duodeck-zram-recompress` marks pages idle every 60 s and recompresses the ones still idle with zstd |
| `vm.swappiness` | 180 |
| `vm.page-cluster` | 0 |
| `vm.watermark_boost_factor` / `watermark_scale_factor` | 0 / 125 |

The files are `etc/systemd/zram-generator.conf`, `etc/sysctl.d/90-zram.conf` and
`usr/local/sbin/duodeck-zram-recompress`. The kernel needs `ZRAM_MULTI_COMP`, `ZRAM_BACKEND_ZSTD` and
`LRU_GEN_ENABLED`.

## No MGLRU `min_ttl_ms`

MGLRU's thrashing guard stays at the kernel default, 0 (off). With it at 1000, kswapd runs the OOM killer whenever no
memory cgroup has pages older than 1 s, however much swap is free. A game that loads more than RAM ages every cgroup
at once, so it races that window: Eden starting ANIMAL WELL was killed 2 of 2 times with 4.0 and 4.4 GB of zram free.

Without the guard the kernel kills only when an allocation really fails:

- Eden with ANIMAL WELL reached the title menu in 8 of 8 cold launches, with up to 4.3 GB of zram in use.
- A test program cycling through more compressible memory than fits in RAM ran for 6 minutes, until zram was 99 %
  full (5.9 GB), without a kill. It slowed to under one pass over its memory per minute, while ssh answered within
  5 s and the Steam session stayed up. With the guard it was killed after 67 s, with 1.4 GB of zram free.
- The same program filling incompressible memory was killed after 36 s, when zram's own pages filled RAM (23 s with
  the guard). ssh answered within 8 s either way, and the Steam session stayed up.

So a game whose working set does not fit in RAM slows down instead of being killed while zram still has room.

## Measurement

Against the old settings (zstd zram at half of RAM, kernel defaults), with a test program standing in for a game (a 1800
MB hot set plus reads from a 512 MB file, 60 s, Steam's home screen behind it, five alternating rounds each): the frame
rates are not distinguishable (median 46.1 against 48.0 frames/s, p = 0.55), the p99 frame time is 52 ms against 76 ms,
and the new settings swap in about three times as many pages. The load never needs more than 700 MB of zram, so it does
not test the larger zram, the recompression or what the OOM killer picks.
