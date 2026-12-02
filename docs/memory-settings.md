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

Against the old settings (zstd zram at half of RAM, kernel defaults), with a test program standing in for a game (a 1800
MB hot set plus reads from a 512 MB file, 60 s, Steam's home screen behind it, five alternating rounds each): the frame
rates are not distinguishable (median 46.1 against 48.0 frames/s, p = 0.55), the p99 frame time is 52 ms against 76 ms,
and the new settings swap in about three times as many pages. The load never needs more than 700 MB of zram, so it does
not test the larger zram, the recompression or what the OOM killer picks.
