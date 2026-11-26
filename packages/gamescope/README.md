# gamescope for PanVK on Mali-G52

Arch's gamescope 3.17.0 with five patches, for the RG DS GPU (Bifrost v7, Mesa 26.3 PanVK).

| Patch | Why |
| --- | --- |
| `0001` makes `nullDescriptor` optional | PanVK has `VK_EXT_robustness2` only on arch 10 and newer, so stock gamescope cannot create a Vulkan device. Without it, unbound slots get small dummy images. `composite.h` now detects an unbound LUT by its size, because a dummy image would pass the old check. |
| `0002` skips a render-only primary node | PanVK reports Panfrost's own card node. The DRM backend now falls back to the display device. |
| `0003` bounds the uniform buffer range | Stock gamescope binds its 8 MiB upload buffer with `VK_WHOLE_SIZE`, above `maxUniformBufferRange`. On arch 7 PanVK has 12 bits for the size, the excess spills into the address, and the screen stays black. |
| `0004` allows uncached mappable memory | PanVK on this GPU has no memory type that is both coherent and cached. Without the patch, `gamescopectl screenshot` crashes gamescope. |
| `0005` locks around closing the display device | At exit one thread closed the KMS device through libseat while another was reading the same seatd socket, so gamescope could abort or hang. |

`VK_EXT_physical_device_drm` needs no shim: PanVK 26.3.1 exposes it, so SteamOSXX's `vk-fake-drm.c` is not
used.

## Build and install

On an arm64 host with Docker:

```bash
packages/gamescope/build.sh
```

The package lands in `out/packages/`. Install it on the device with `pacman -U`, and add `IgnorePkg = gamescope`
to `/etc/pacman.conf` so a repository update does not replace it.

PanVK ignores arch 7 GPUs unless `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1` is set for gamescope. This is Mesa's own
variable. As root from a console, with `XDG_RUNTIME_DIR` set:

```bash
PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1 seatd-launch -- gamescope --backend drm -- vkcube --wsi xcb
```

## Checked from source only (Mesa 26.3.1)

On arch 7, PanVK has Vulkan 1.3, DRM format modifiers with storage use on linear images, dma-buf import and
export, `VK_EXT_queue_family_foreign` and every other extension and feature gamescope enables.

## Tested in Docker (lavapipe 26.3.1, not PanVK)

A build with patches `0001` and `0002` ran `vkcube` on the headless backend with the validation layer, once with
`robustness2` visible and once with it hidden. The two screenshots were byte-identical. A local test shim hid the
extension and, in both runs, faked dma-buf export, which Docker's VM cannot do. Both runs also aborted on exit.

With dummy images the only extra validation messages are `06415`, `12397` and `01948`, all from the NV12 dummy
view. gamescope's texture code creates every sampled NV12 view like this. `01948` takes the place of `09506`,
which the `nullDescriptor` path reports for the same YCbCr slot. The remaining messages appear in both runs.

This did not cover video (NV12) layers, HDR or custom LUTs, dma-buf sharing or KMS.

## Tested on the RG DS

Package 3.17.0-1.2 on DuoDeck (Arch Linux ARM, kernel 7.2.11-duodeck, Mesa 26.3.1), DRM backend, 640x480 at
60 Hz on `DSI-2`. Pictures were checked with captures of the display's primary plane while the client was paused.
The capture tool reads the live buffer slowly, so a capture of a moving picture mixes several frames.

- PanVK creates the device with the dummy images, and patch `0002` moves from `card1` to the display on `card0`.
- `vkcube` and fullscreen `glxgears` render correctly through Xwayland.
- `gamescopectl screenshot` works.
- Without `0003`, frames were presented at about 58 fps but the panel stayed black.
- With cached shaders: `vkcube` ran 600 frames at 23 fps (startup included), `glxgears` at 20 to 22 fps.
  `--disable-color-management` made no difference. An earlier run, still compiling shaders, measured `vkcube` at
  27 to 31 fps. gamescope composited every frame itself in the runs where the display planes were checked. The
  cause of the low rate is not known.
- gamescope compiles its shader variants in a background thread. Until they are cached this keeps one CPU core
  busy for minutes (about 190 s in one run with a partly filled cache), then about 2 s on later starts.

Problems seen:

- Three GPU page faults (`VA 0x000000000A001240`, `JOB_BUS_FAULT`), two with 1.1 and one with 1.2. Each was
  logged in the same second that a test script killed its client. The cause is not known.
- With 1.2, gamescope sometimes aborted on exit (`wlr_session_destroy: Assertion ... failed`) after libseat read
  an unexpected reply from seatd. Earlier runs without `0005` also had two exits that hung until a timeout (one while
  another test was loading the CPU). In a test that started gamescope with `glxgears` for 6 s and then let it
  exit, 1.2 aborted in 2 of 10 runs. With `0005`, 40 of 40 runs of a package with it exited cleanly. One earlier run with the
  validation layer segfaulted on exit; that case was not retested.
- The display driver reports no syncobj support, so gamescope does not offer explicit sync.

Not tested: games, input, video (NV12) layers, HDR, scaling filters, audio capture and the second screen.

## Expected limits

- PanVK cannot export or import timeline semaphores on arch 7. gamescope needs that for preemptive upscaling
  and for merging partial window updates. Both should fail with a `vkCreateSemaphore` error in the log.
- It also needs the import for clients that use explicit sync. The DRM backend offers explicit sync only if the
  display driver reports `DRM_CAP_SYNCOBJ`; if the log shows `Using explicit sync`, set the
  `drm_debug_disable_explicit_sync` convar. The nested Wayland backend always offers it.
- ReShade effects can still write null descriptors. Do not use `--reshade-effect`.
