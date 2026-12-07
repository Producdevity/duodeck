# Memory settings

The RG DS has 3 GB of RAM shared with the GPU. Swap is zram only.

| Setting | Value |
| --- | --- |
| zram size | twice RAM (5.8 GB), `lzo-rle` for live swapping |
| zram recompression | `duodeck-zram-recompress` marks pages idle every 60 s and recompresses those still idle with zstd |
| `vm.swappiness` | 180 |
| `vm.page-cluster` | 0 |
| `vm.watermark_boost_factor` / `watermark_scale_factor` | 0 / 125 |

Files: `etc/systemd/zram-generator.conf`, `etc/sysctl.d/90-zram.conf`, `usr/local/sbin/duodeck-zram-recompress`. The
kernel needs `ZRAM_MULTI_COMP`, `ZRAM_BACKEND_ZSTD` and `LRU_GEN_ENABLED`.

## No MGLRU `min_ttl_ms`

MGLRU's thrashing guard stays at the kernel default, 0 (off). At 1000, kswapd runs the OOM killer whenever no cgroup has
pages older than 1 s, however much swap is free: a game that loads more than RAM ages every cgroup at once, and Eden
starting ANIMAL WELL was killed 2 of 2 times with 4.0 and 4.4 GB of zram free. Without the guard the kernel kills only
when an allocation really fails:

- Eden reached ANIMAL WELL's title menu in 8 of 8 cold launches, with up to 4.3 GB of zram in use.
- A program cycling through more compressible memory than fits in RAM ran 6 minutes until zram was 99 % full, without a
  kill, while ssh answered within 5 s. With the guard it died after 67 s with 1.4 GB of zram free.
- Filling incompressible memory is killed either way (36 s without the guard, 23 s with), and ssh and the Steam session
  stay up.

A game whose working set does not fit in RAM slows down instead of being killed while zram has room.

## Against the old settings

Old settings: zstd zram at half of RAM, kernel defaults. A test program stood in for a game (1800 MB hot set plus reads
from a 512 MB file, 60 s, Steam's home screen behind it, five alternating rounds): frame rates are not distinguishable
(median 46.1 against 48.0 frames/s, p = 0.55), p99 frame time 52 ms against 76 ms, and the new settings swap about three
times as many pages. The load needs under 700 MB of zram, so it does not test the larger zram, the recompression or what
the OOM killer picks.
