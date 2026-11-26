# gamescope for PanVK on Mali-G52

Arch's gamescope 3.17.0 with two patches, for the RG DS GPU (Bifrost v7, Mesa 26.3 PanVK).

| Patch | Why |
| --- | --- |
| `0001` makes `nullDescriptor` optional | PanVK has `VK_EXT_robustness2` only on arch 10 and newer, so stock gamescope cannot create a Vulkan device. Without it, unbound slots get small dummy images. `composite.h` now detects an unbound LUT by its size, because a dummy image would pass the old check. |
| `0002` skips a render-only primary node | PanVK reports Panfrost's own card node. The DRM backend now falls back to the display device. |

`VK_EXT_physical_device_drm` needs no shim: PanVK 26.3.1 exposes it, so SteamOSXX's `vk-fake-drm.c` is not
used.

## Build and install

On an arm64 host with Docker:

```bash
packages/gamescope/build.sh
```

The package lands in `out/packages/`. Install it on the device with `pacman -U`, and add `IgnorePkg = gamescope`
to `/etc/pacman.conf` so a repository update does not replace it.

PanVK ignores arch 7 GPUs unless `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1` is set for gamescope.

## Checked from source only (Mesa 26.3.1)

On arch 7, PanVK has Vulkan 1.3, DRM format modifiers with storage use on linear images, dma-buf import and
export, `VK_EXT_queue_family_foreign` and every other extension and feature gamescope enables.

## Tested in Docker (lavapipe 26.3.1, not PanVK)

The built package ran `vkcube` on the headless backend with the validation layer, once with `robustness2`
visible and once with it hidden. The two screenshots were byte-identical. A local test shim hid the extension
and, in both runs, faked dma-buf export, which Docker's VM cannot do. Both runs also aborted on exit.

With dummy images the only extra validation messages are `06415`, `12397` and `01948`, all from the NV12 dummy
view. gamescope's texture code creates every sampled NV12 view like this. `01948` takes the place of `09506`,
which the `nullDescriptor` path reports for the same YCbCr slot. The remaining messages appear in both runs.

This did not cover video (NV12) layers, HDR or custom LUTs, dma-buf sharing or KMS.

## Untested until it runs on the RG DS

- Device creation, composition and KMS scanout on PanVK and the RK3568 display.
- Whether patch `0002` picks the right card.
- Performance.

## Expected limits

- PanVK cannot export or import timeline semaphores on arch 7. gamescope needs that for preemptive upscaling
  and for merging partial window updates. Both should fail with a `vkCreateSemaphore` error in the log.
- It also needs the import for clients that use explicit sync. The DRM backend offers explicit sync only if the
  display driver reports `DRM_CAP_SYNCOBJ`; check the log for `Using explicit sync`, and if it appears, set the
  `drm_debug_disable_explicit_sync` convar. The nested Wayland backend always offers it.
- ReShade effects can still write null descriptors. Do not use `--reshade-effect`.
