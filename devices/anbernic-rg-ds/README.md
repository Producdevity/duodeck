# Anbernic RG DS

Measured on one unit. Hardware facts come from ROCKNIX 20261101 (kernel 7.2.11) unless a section says otherwise.

## SoC and memory

| | |
|---|---|
| SoC | Rockchip RK3568 (the chip's OTP, `/sys/bus/nvmem/devices/rockchip-otp0/nvmem` bytes 0-3, reads `RK` `35 68`). ROCKNIX ships it in its RK3566 image |
| CPU | 4x Cortex-A55, 408 MHz to 1.99 GHz; ARMv8.2 with LSE atomics, `lrcpc`, `asimddp` |
| RAM | 3 GB (2979 MiB visible) |
| GPU | Mali-G52 (arch 7.4.0, r1p0), devfreq 200-800 MHz |
| Storage | 32 GB eMMC with the stock Android, one microSD slot |

The CPU runs the `performance` governor. `schedutil` saved 139 mW at Steam's home screen on battery but nothing in Balatro
(4.42 W against 4.34 W) and lowered the 1 % low from 24.2 to 22.9 fps, so it is not used.

## Displays and touch

Two 640x480 MIPI-DSI panels on separate DSI controllers (`dsi@fe060000`, `dsi@fe070000`), both on DRM `card0` as `DSI-1`
and `DSI-2`. ROCKNIX uses `DSI-2` as its main screen. Each panel has its own Goodix touchscreen (`0416:038f`), on I2C
buses `fe5c0000` and `fe5e0000`.

Each backlight is a `pwm-backlight` on a 25 kHz PWM with a 24 MHz clock, so one tick is 41.7 ns (0.167 % duty). The device
tree gives both a table of 1601 levels (`max_brightness` 1600) following CIE 1931 lightness from 0.7 % duty to 100 %
([0005](patches/0005-dts-rg-ds-backlight-levels-that-start-at-a-visible-duty.patch)); level 0 switches the backlight off.
The kernel's default table started at 0 % duty, so Steam's saved lowest setting (0.01, level 16 of 1666) was 0 ns of duty
and both screens stayed black; level 16 is now 167 ns (0.7 %). The top panel is `backlight0`, as Steam and gamescope
expect ([0003](patches/0003-dts-rg-ds-poll-sticks-at-250-hz-and-top-backlight-first.patch)).

## Controls

The built-in controls are kernel input devices: `adc-joystick` (both sticks), `gpio-keys-control` (buttons),
`adc-keys-home`, `adc-keys-play`, `gpio-keys-volume`, `rk805 pwrkey`, a lid sensor (`gpio-keys-hall`) and `pwm-vibrator`.
ROCKNIX merges them through InputPlumber into a virtual DualSense. DuoDeck merges them into a virtual Steam Deck
controller instead, a USB device on `vhci_hcd` that Steam reads through hidraw. `hid-generic` drives it: `hid-steam` is
blacklisted, because it removed and re-added its evdev nodes each time Steam opened or closed hidraw, and Steam's joystick
scan sometimes crashed on that.

**Sticks.**

- The stick ADC reads high when pushed up, so the device tree reverses both Y ranges
  ([0001](patches/0001-dts-rg-ds-invert-stick-y.patch)). Mainline adc-joystick inverted each axis around the range of the
  axis with the channel's index instead of its own, which turned left Y into its negative
  ([0002](patches/0002-input-adc-joystick-invert-around-the-axis-own-range.patch)).
- Each unit's sticks rest off centre (5-17 % on the first unit) and reach unevenly, and the RG DS stores no factory
  calibration. **Calibrate sticks** on the bottom screen's Controls page runs `duodeck-stick-calibrate` once per unit,
  recording each axis's rest and ends and the edge's radius in 64 directions in
  `/etc/inputplumber/calibration/adc-joystick` (kept across reboots; InputPlumber reloads it when it changes).
  InputPlumber ([0007](../../packages/inputplumber/README.md)) maps rest to centre and scales each position along its
  direction so the edge lands on the unit circle: full deflection, never more, with a linear inner range. The tool's own
  live readings are the kernel's, before calibration; the stick test on the Controls page shows what Steam gets.
- The ADC is noisy (standard deviation 2.3-5.1 counts per axis at rest, of about 400 each way). The device tree's
  `abs-fuzz` of 32 hid that in the kernel but made a stick rolled slowly along its edge move in steps, so
  `71-duodeck-sticks.rules` sets the fuzz to 0 and InputPlumber filters each stick instead: a 1€ filter on the 2D
  position and no report until it moved 0.4 % of full deflection (`sticks` in `50-anbernic_rg_ds.yaml`).
- The kernel polls the sticks and `adc_keys_home` every 4 ms, a Deck's 250 Hz ([0003](patches/0003-dts-rg-ds-poll-sticks-at-250-hz-and-top-backlight-first.patch)).
  `input-poller` used delayed work, which at HZ=250 cannot run faster than every 8 ms; it now polls on an hrtimer
  ([0004](patches/0004-input-poller-poll-on-an-hrtimer.patch)). Measured with the fuzz at 0: 250 stick reports/s reach
  Steam's hidraw node against 114/s with delayed work, poll spacing 4.0 ms (p99 4.6) against 8.0 ms, mean latency from a
  stick change to Steam about 2.9 ms against 4.9 ms. Cost: poll work 2.4-2.5 % of a core against 1.3 %, and on battery at
  Steam's home screen (2.22 W) polling every 4 ms drew 40 mW more than no polling. `CONFIG_HZ=1000` with the old poller
  also reaches 4 ms but costs the whole system (710 more timer interrupts/s at rest, 1.5-8 % less `stress-ng` throughput).
  The interval cannot be raised at runtime: sysfs caps it at the device tree's value.

**Steam crash restarts.** When Steam crashes, `duodeck-steam` starts it again in the session. The crashed Steam's web
helper keeps running for about 10 s and a Steam started in that time fails to launch its own, leaving its home screen deaf
to the controller (9 of 20 crash restarts). `duodeck-steam` now stops a leftover web helper first (0 of 12 restarts
lost the controller).

**Trackpads.** While the bottom screen app's Trackpads page is shown, the bottom touch panel acts as the Deck's two
trackpads through a uinput device and a patched InputPlumber; see [docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads).

## Other hardware

- Audio: RK817 codec (ALSA card `rk817_ext`).
- Wi-Fi: Realtek RTL8821CS on SDIO (`rtw88_8821cs`).
- **Sleep**: the kernel offers `s2idle` and `deep`. Steam's Sleep, idle sleep and closing the lid suspend with `s2idle`
  (`/etc/systemd/sleep.conf.d/50-duodeck.conf`). The face buttons, the D-pad, Start, Select and Menu wake it
  ([0006](patches/0006-dts-rg-ds-wake-from-sleep-with-the-buttons.patch)), and so does plugging in or unplugging the
  charger. The power key and the lid are set up as wake sources but not yet tried on a sleeping device. The shoulder,
  stick and volume buttons do not wake it, because they can be pressed with the lid closed. `deep` does not
  come back: a `deep` suspend with a 20 s RTC alarm stayed asleep through the alarm and a power key press, and the
  device had to be powered off by holding the power key (the kernel has no RAM console, so the hang point is unknown).
  - Before sleeping, InputPlumber unplugs its virtual Deck pad (`inputplumber-suspend.service`), because `vhci_hcd`
    refuses to suspend with a device attached (`-EBUSY`).
  - After a sleep Steam started, the sleep hook (`/usr/lib/systemd/system-sleep/duodeck`) tells Steam's UI the system resumed
    (`steam-ui-resume`, `SuspendResumeStore.InitiateResume()` over steam-effects' DevTools relay); otherwise Steam stays on
    its "going to sleep" video with the game frozen.
  - rtw88 resumes the Wi-Fi chip by itself. Unbinding it around a sleep makes iwd create a new interface (`wlan1`, ...).
  - systemd's service watchdogs use `CLOCK_MONOTONIC`, which stops during s2idle, so they stay on. The SoC watchdog
    (`RuntimeWatchdogSec=40s`, `dw_wdt`) gates its clocks in suspend.
  - `duodeck-sleep status` lists the wake sources; `duodeck-sleep test [secs]` sleeps with an RTC alarm as fallback and
    prints what woke the device (needs someone at the device).

## GPU drivers

The GPU runs either Panfrost (Mesa) or Arm's `mali_kbase` with the libmali blob; ROCKNIX defaults to libmali. DuoDeck uses
Panfrost. Vulkan as reported by libmali g29p1 (`vulkaninfo`, API 1.3.303):

- Presentation only through `VK_KHR_wayland_surface` and `VK_KHR_display`, so X11 clients cannot present.
- Has `VK_EXT_robustness2`, geometry and tessellation shaders, transform feedback, `VK_EXT_image_drm_format_modifier` and
  dma-buf import.
- Lacks `VK_EXT_physical_device_drm`, `VK_EXT_depth_clip_enable`, BC texture compression, `depthClamp`, `fillModeNonSolid`,
  `shaderClipDistance` and `descriptorIndexing`.
- Advertises `nullDescriptor`, but its shader compiler crashes on pipelines that use null descriptors
  ([azahar#2868](https://github.com/azahar-emu/azahar/pull/2868)).

## Boot

The device boots from the microSD card with U-Boot and `extlinux/extlinux.conf`, device tree
`rk3568-anbernic-rg-ds.dtb`. Serial console: `ttyS2` at 1500000 baud. The eMMC and the card each carry a Rockchip loader
(`RKNS`) at sector 64. ROCKNIX's RK3566 kernel config has user namespaces, kexec and `HID_STEAM` disabled.

## DuoDeck image

- Kernel: kernel.org 7.2.11 as `7.2.11-duodeck`, with the patches, config, device tree and panel driver of ROCKNIX commit
  `cefc143` (the 20261101 release) and [kernel.config](kernel.config) on top. No initramfs. The built device tree is
  byte-identical to ROCKNIX's. Arm's `mali_kbase` module is not built.
- Bootloader: sectors 64-32767 of ROCKNIX's `RK3566 Specific` 20261101 image (its U-Boot for `extlinux.conf` with a
  device tree).
- Userspace: Arch Linux ARM with systemd and Mesa (`vulkan-panfrost`).
- Card layout: GPT, 256 MiB FAT boot partition at 16 MiB, then the ext4 root, grown on first boot (see
  [install.md](../../docs/install.md)).
- Kernel options checked in `/proc/config.gz`: `USER_NS`, `HIDRAW`, `UHID`, `ZSWAP`, `DAMON`, `DAMON_RECLAIM`,
  `DAMON_LRU_SORT`, `ZRAM_TRACK_ENTRY_ACTIME` and Landlock built in; `HID_STEAM`, `USBIP_CORE`, `USBIP_VHCI_HCD`,
  `DRM_PANFROST` and `ZRAM` as modules; `KEXEC` off.
- First boot on a 64 GB card (commit `52c9b02`): 2.8 s kernel and 7.0 s userspace, no failed units; `panfrost` 1.6.0 bound
  to `mali-g52 id 0x7402`; both panels at 640x480; Wi-Fi and SSH worked; both touchscreens, sticks, buttons, lid, power,
  vibrator and sound card present.

### Network

NetworkManager manages Wi-Fi through iwd (`/etc/NetworkManager/conf.d/duodeck.conf`); systemd-networkd keeps wired
interfaces (`20-dhcp.network` matches `Type=ether`, NetworkManager leaves `type:ethernet` unmanaged); systemd-resolved
does DNS and mDNS, so `duodeck.local` answers. `duodeck-wifi.service` turns `/boot/wifi.txt` into an iwd network on first
boot and NetworkManager mirrors iwd's known networks. NetworkManager's connectivity check is off.

Steam asks NetworkManager for the connection state and waits 10 s at login when it finds none. With NetworkManager, login
to logon went from 14.3-15.6 s to 5.7-6.9 s and to the home screen from 25.0-28.8 s to 17.6-21.0 s (NetworkManager 1.58.1,
three `duodeck-steam-restart` runs each). Costs: about 37 MB resident (23 MB PSS), 1-2 s more userspace boot time, and
the lease address changes once after the switch. NetworkManager takes Wi-Fi down during sleep (logind's sleep signal) and
brings it back about 4 s after the wake press, so SSH is not reachable while the device sleeps; the radio uses no power
while asleep.

### Desktop mode

Steam's "Switch to Desktop" opens a labwc desktop on both screens; see [docs/desktop.md](../../docs/desktop.md).
