# Memory settings

The RG DS has 3 GB of RAM, shared with the GPU. Swap is zram only.

| Setting | Value |
| --- | --- |
| zram size | twice RAM (5.8 GB), `lzo-rle` for live swapping |
| zram recompression | `duodeck-zram-recompress` marks pages idle every 60 s and recompresses the ones still idle with zstd |
| `vm.swappiness` | 180 |
| `vm.page-cluster` | 0 |
| `vm.watermark_boost_factor` / `watermark_scale_factor` | 0 / 125 |
| MGLRU `min_ttl_ms` | 1000, so a working set younger than 1 s is not evicted and the OOM killer runs instead |

The files are `etc/systemd/zram-generator.conf`, `etc/sysctl.d/90-zram.conf`, `usr/lib/tmpfiles.d/duodeck-mglru.conf`
and `usr/local/sbin/duodeck-zram-recompress`. The kernel needs `ZRAM_MULTI_COMP`, `ZRAM_BACKEND_ZSTD` and
`LRU_GEN_ENABLED`.

## Measurement

A test program stands in for a game: a 1800 MB hot set with 80 % of accesses in its first quarter, plus reads from a
512 MB file, for 60 s, with Steam's home screen running behind it. Each round starts from a fresh Steam session. The
old settings (zstd zram at half of RAM, kernel defaults) against these, alternating, five rounds each on 2026-11-30
after a discarded warm-up (RG DS, kernel 7.2.11, gamescope 3.17.0-1.10, Mesa 1:26.3.1-3.1). The frames are the test
program's own, not a game's.

| | old settings | these settings |
| --- | --- | --- |
| frames/s, per round | 48.7, 46.5, 48.0, 58.5, 29.2 | 47.7, 43.4, 54.7, 46.1, 42.7 |
| frames/s, median (mean, spread) | 48.0 (46.2, sd 10.6) | 46.1 (46.9, sd 4.8) |
| p99 frame time, median | 76 ms | 52 ms |
| memory stall (PSI full), mean | 10.6 % | 9.2 % |
| pages swapped in, median | 110 000 | 406 000 |

The frame rates are not distinguishable (exact two-sided permutation test, p = 0.55). The old settings had one round at
29 fps; the new ones stayed between 43 and 55. An earlier run on 2026-11-26 had the old settings ahead (median 60.6
against 50.5 frames/s, four rounds each); together with this run the 18 rounds give medians of 48.7 and 48.9. The new
settings swap in about three times as many pages under this load. This load never needs more than 700 MB of zram, so
it does not test the larger zram or the recompression, and it does not test what the OOM killer picks.
