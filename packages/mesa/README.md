# Mesa for the RG DS

Arch Linux ARM's mesa 26.3.1-3, same source and options, with these changes. `build.sh` keeps two of the packages it
builds: `mesa` and `vulkan-panfrost` (PanVK).

| Change | Why |
| --- | --- |
| `0001` fixes the types of the `panfrost_vdrm` functions | Arch's own patch, kept as it is. |
| `0002` keeps the CPU mapping of cached buffers | Panfrost unmapped a buffer when it went back to its cache, so a buffer taken from the cache again was mapped anew and every page the CPU touched faulted. Games that stream vertex and uniform data paid that every frame. Titan Souls (Proton) title screen: 45.2-45.9 fps before, 56.1-58.6 after; page faults per 20 s from 1.4 million to about 40,000. |
| `0003` lets Mesa's GL worker thread map buffers from the game's thread | Mesa's GL worker thread (glthread) moves the driver's work off the thread that makes a game's GL calls. Mesa starts it only for a driver that allows buffer maps from that thread while the worker uses the context, and Panfrost did not, so `mesa_glthread=true` did nothing. Those maps touch no context state in Panfrost except where the transfer record was allocated, which now comes from the heap for them. Without `mesa_glthread=true` nothing changes: Mesa leaves the thread off on a CPU with four cores. Half-Life (FEX, pass-through) opening tram ride: 32.9 fps without, 38.4 fps with; slowest 5 % from 39-72 ms to 30-55 ms. Portal (FEX, pass-through, low settings), opening cell: 33.5 fps without, 41.6 with; with the portals open 8.8 and 8.5 against 12.5 and 11.7. |
| `0004` drops the label and madvise ioctls when Panfrost reuses a cached buffer | Every trip of a buffer through Panfrost's cache cost four ioctls (a label and a madvise on the way in and on the way out), and batch pools and shadowed buffers make that trip hundreds of times per frame. The kernel label is now set only when a buffer is allocated, and a cached buffer is offered to the kernel's shrinker only after a second in the cache; buffers are still freed after two to three seconds there. Portal (FEX, pass-through, glthread), portals open: label and madvise ioctls from 572 to 9-24 per frame, 12.3 / 11.4 fps to 13.1 / 12.0. |
| `0005` makes OpenGL games obey Steam's frame limit | SteamOS's DRI3 patch (Samuel Pitoiset, from Bas Nieuwenhuizen's). Gamescope writes 1 into the file named by `GAMESCOPE_LIMITER_FILE` while a frame limit is set; the patch then forces swap interval 1 on GL windows, so a game that turned vsync off waits for gamescope's frame callbacks instead of running uncapped. Without it Steam's limit only reached games that sync by themselves. `glxgears` with `vblank_mode=0` under the Steam session, Steam's limit at 60: 3.3 ran 315-510 fps whatever the file said; 3.4 ran 837-877 fps with the file at 0 and 60.0 fps with the file at 1 and with gamescope's own file. A limit of 30 was not tried: Steam sets the limit itself and rewrites it at once, so it needs the QAM slider. |
| `0006` backs 2x MSAA with 4x in PanVK | The Mali-G52 has no 2x sample pattern, so PanVK does not offer 2x, but Eden passes a game's 2x MSAA straight to Vulkan. PanVK took it and built a framebuffer with 2 samples and the 4x pattern, and the GPU hung on every frame of it. 2x images now get 4x storage and 2x drawing runs at 4x, so everything agrees on a count the GPU supports. Eden, a game with 2x MSAA on its title screen: 196 GPU timeouts in 240 s and no frames before; no timeouts and 9.0 fps on the correct image after. |
| `0007` keeps PanVK's fragment jobs inside the framebuffer | PanVK's area to draw can reach past the framebuffer (alignment for compressed images, or an app's render area). The framebuffer's own bounds are clamped, but PanVK's fragment job on the G52 was not, so a job that reached past the edge failed with `TILE_RANGE_FAULT` and that pass was lost. The job's bounds are now clamped too, as Panfrost's GL driver already does. Eden at 0.5x resolution: 2 faults about 35 s after launch in each of two runs before, none in a run after. |
| `0008` makes ASTC mipmaps for `GL_GENERATE_MIPMAP` | `glGenerateMipmap` rejects ASTC, but the older `GL_GENERATE_MIPMAP` texture setting does not. The GPU cannot render into ASTC, so Mesa fell back to its software path, which has no uncompressed format for ASTC and overran its buffers. Mesa now decodes the base level, halves it level by level and encodes each level with a small ASTC encoder (one partition, 8-bit endpoints fitted by least squares, 3x3 or 4x4 weights). The Swapper's port uploads its font and detail textures as ASTC level 0 only and asks for the rest this way; with the levels missing the textures were incomplete and every letter drew as a white box. Its menu and hint text now draw; menu 61.9 fps before, 60.6 after; first scene 40.0 fps (40.4 in the earlier pass). Making the levels of one 1024x2048 font takes about 0.75 s at load. Other titles unchanged: Titan Souls title 56.6 fps, TIS-100 on PanVK 63.5, OpenBlok and Brotato menus 59.7 and 57.9. |
| `0009` names ASTC HDR formats in `_mesa_compressed_format_to_glenum` | Panfrost offers ASTC HDR, so an ASTC texture gets Mesa's float ASTC format, which this lookup did not list: asking GL for the texture's internal format logged an implementation error and returned 0. |
| `0010` runs PanVK's vertex/tiler work beside the previous fragment job | On Job Manager GPUs such as the G52, PanVK queued each batch's vertex/tiler jobs behind the previous batch's fragment job, so the two job slots never worked at the same time. The two chains are now submitted apart: a vertex/tiler chain waits for earlier fragment work only when a barrier needs it or when it reuses a tiler or polygon heap slot that fragment work still reads, and both heaps have two slots for this. Ball x Pit (DXVK) in its town, same save and view, 20 s twice: 8.6 and 8.5 fps before, 9.3 and 9.2 after; the two slots were busy for 8.9 G GPU cycles in 8.0 G cycles of GPU time over 10 s, against 7.8 G in 7.8 G before. |
| No llvmpipe, softpipe or lavapipe | Every GL and Vulkan program on DuoDeck must draw on the GPU. Without the software rasterisers, a program that cannot use Panfrost or PanVK fails at start instead of running slowly on the CPU. The `vulkan-swrast` package is gone with lavapipe. |

## Measured as installed

The system package against Arch Linux ARM's `mesa 1:26.3.1-3`, two rounds (Proton 11.0 ARM64, no input to the games):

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
