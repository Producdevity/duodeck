# Mesa for the RG DS

Arch Linux ARM's mesa 26.3.1-3, same source and options, with these changes:

| Change | Why |
| --- | --- |
| `0001` fixes the types of the `panfrost_vdrm` functions | Arch's own patch, kept as it is. |
| `0002` keeps the CPU mapping of cached buffers | Panfrost unmapped a buffer when it went back to its cache, so a buffer taken from the cache again was mapped anew and every page the CPU touched faulted. Games that stream vertex and uniform data paid that every frame. Titan Souls (Proton) title screen: 45.2-45.9 fps before, 56.1-58.6 after; page faults per 20 s from 1.4 million to about 40,000. |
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
