# Mesa for the RG DS

Arch Linux ARM's mesa 26.3.1-3, same source and options, with these changes:

| Change | Why |
| --- | --- |
| `0001` fixes the types of the `panfrost_vdrm` functions | Arch's own patch, kept as it is. |
| `0002` keeps the CPU mapping of cached buffers | Panfrost unmapped a buffer when it went back to its cache, so a buffer taken from the cache again was mapped anew and every page the CPU touched faulted. Games that stream vertex and uniform data paid that every frame. Titan Souls (Proton) title screen: 45.2-45.9 fps before, 56.1-58.6 after; page faults per 20 s from 1.4 million to about 40,000. |
| `0003` lets Mesa's GL worker thread map buffers from the game's thread | Mesa's GL worker thread (glthread) moves the driver's work off the thread that makes a game's GL calls. Mesa starts it only for a driver that allows buffer maps from that thread while the worker uses the context, and Panfrost did not, so `mesa_glthread=true` did nothing. Those maps touch no context state in Panfrost except where the transfer record was allocated, which now comes from the heap for them. Without `mesa_glthread=true` nothing changes: Mesa leaves the thread off on a CPU with four cores. Half-Life (FEX, pass-through) opening tram ride, 4 runs in alternating order, the last 2 on this package as installed: 32.9 fps without, 38.4 fps with (28.1-35.5 and 37.4-39.8 per run); slowest 5 % from 39-72 ms to 30-55 ms; the game's main thread from 24-35 ms to 12-15 ms per frame. Portal (FEX, pass-through, low settings), opening cell: 33.5 fps without, 41.6 with this package; with the portals open 8.8 and 8.5 against 12.5 and 11.7 (one run each; the run without used the same patch in a side build). |
| `0004` drops the label and madvise ioctls when Panfrost reuses a cached buffer | Every trip of a buffer through Panfrost's cache cost four ioctls (a label and a madvise on the way in and on the way out), and batch pools and shadowed buffers make that trip hundreds of times per frame. The kernel label is now set only when a buffer is allocated, and a cached buffer is offered to the kernel's shrinker only after a second in the cache; buffers are still freed after two to three seconds there. Portal (FEX, pass-through, glthread), portals open, 4 runs in alternating order: label and madvise ioctls from 572 to 9-24 per frame, the GL worker thread from 29.9-31.2 to 27.7-28.6 ms of CPU per frame, 12.3 / 11.4 fps to 13.1 / 12.0. |
| `0005` makes OpenGL games obey Steam's frame limit | SteamOS's DRI3 patch (Samuel Pitoiset, from Bas Nieuwenhuizen's). Gamescope writes 1 into the file named by `GAMESCOPE_LIMITER_FILE` while a frame limit is set; the patch then forces swap interval 1 on GL windows, so a game that turned vsync off waits for gamescope's frame callbacks instead of running uncapped. Without it Steam's limit only reached games that sync by themselves. `glxgears` with `vblank_mode=0` under the Steam session, 12 s, two runs each, Steam's limit at 60: 3.3 ran 315-510 fps whatever the file said; 3.4 ran 837 and 877 fps with the file at 0 and 60.0 fps with the file at 1 and with gamescope's own file. A limit of 30 was not tried: Steam sets the limit itself and rewrites it at once, so it needs the QAM slider. |
| No llvmpipe, softpipe or lavapipe | Every GL and Vulkan program on DuoDeck must draw on the GPU. Without the software rasterisers, a program that cannot use Panfrost or PanVK fails at start instead of running slowly on the CPU. The `vulkan-swrast` package is gone with lavapipe. |

## Measured as installed

The system package against Arch Linux ARM's `mesa 1:26.3.1-3`, swapped with `pacman -U` and a Steam restart, two
rounds in opposite order on 2026-11-30 (Proton 11.0 ARM64, no input to the games):

| Scene | Arch package | This package |
| --- | --- | --- |
| Titan Souls title screen | 43.3, 41.7 fps | 55.8, 55.7 fps |
| Titan Souls first area | 35.0, 34.7 fps | 38.7, 40.6 fps |
| Hotline Miami main menu (60 fps cap) | 57.3, 54.7 fps | 59.4, 58.7 fps |

## Build and install

On an arm64 host with Docker:

```bash
packages/mesa/build.sh
```

The `mesa` package lands in `out/packages/`. `tools/build-rootfs.sh` installs it into the image.
