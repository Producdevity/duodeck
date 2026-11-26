# Anbernic RG DS

Measured on one unit running ROCKNIX 20261101 (kernel 7.2.11).

## SoC and memory

| | |
|---|---|
| SoC | Rockchip RK3568. The chip's OTP (`/sys/bus/nvmem/devices/rockchip-otp0/nvmem`, bytes 0-3) reads `RK` `35 68`. ROCKNIX ships it in its RK3566 image. |
| CPU | 4x Cortex-A55, 408 MHz to 1.99 GHz. ARMv8.2 features include LSE atomics (`atomics`), `lrcpc` and `asimddp`. |
| RAM | 3 GB (2979 MiB visible to Linux) |
| GPU | Mali-G52 (arch 7.4.0, r1p0), devfreq 200-800 MHz |
| Storage | 32 GB eMMC with the stock Android, one microSD slot |

## Displays and touch

Two 640x480 MIPI-DSI panels on separate DSI controllers (`dsi@fe060000`, `dsi@fe070000`), both on DRM
`card0` as `DSI-1` and `DSI-2`. ROCKNIX uses `DSI-2` as its main screen.

Each panel has its own Goodix touchscreen (`0416:038f`), on I2C buses `fe5c0000` and `fe5e0000`.

## Controls

The built-in controls are several kernel input devices: `adc-joystick` (both sticks), `gpio-keys-control`
(buttons), `adc-keys-home`, `adc-keys-play`, `gpio-keys-volume`, `rk805 pwrkey`, a lid sensor
(`gpio-keys-hall`) and `pwm-vibrator`. ROCKNIX merges them through InputPlumber into one virtual
DualSense.

## Other hardware

- Audio: RK817 codec (ALSA card `rk817_ext`).
- Wi-Fi: Realtek RTL8821CS on SDIO (`rtw88_8821cs`).
- Sleep: the kernel offers `s2idle` and `deep`.

## GPU drivers

The GPU runs either Panfrost (Mesa) or Arm's `mali_kbase` with the libmali blob; ROCKNIX defaults to
libmali. Vulkan as reported by libmali g29p1 (`vulkaninfo`, API 1.3.303):

- Presentation through `VK_KHR_wayland_surface` and `VK_KHR_display` only, so X11 clients cannot present.
- Has `VK_EXT_robustness2`, geometry and tessellation shaders, transform feedback,
  `VK_EXT_image_drm_format_modifier` and dma-buf import.
- Lacks `VK_EXT_physical_device_drm`, `VK_EXT_depth_clip_enable`, BC texture compression, `depthClamp`,
  `fillModeNonSolid`, `shaderClipDistance` and `descriptorIndexing`.
- Advertises `nullDescriptor`, but its shader compiler crashes on pipelines that use null descriptors
  ([azahar#2868](https://github.com/azahar-emu/azahar/pull/2868)).

## Boot

ROCKNIX boots from the microSD card with its own U-Boot and `extlinux/extlinux.conf`, device tree
`rk3568-anbernic-rg-ds.dtb`. Serial console: `ttyS2` at 1500000 baud. The eMMC and the card each carry
a Rockchip loader (`RKNS`) at sector 64.

ROCKNIX's RK3566 kernel config has user namespaces, kexec and `HID_STEAM` disabled.
