# Anbernic RG DS

Measured on one unit. Hardware facts come from ROCKNIX 20261101 (kernel 7.2.11) unless a section says
otherwise.

## SoC and memory

| | |
|---|---|
| SoC | Rockchip RK3568. The chip's OTP (`/sys/bus/nvmem/devices/rockchip-otp0/nvmem`, bytes 0-3) reads `RK` `35 68`. ROCKNIX ships it in its RK3566 image. |
| CPU | 4x Cortex-A55, 408 MHz to 1.99 GHz. ARMv8.2 features include LSE atomics (`atomics`), `lrcpc` and `asimddp`. |
| RAM | 3 GB (2979 MiB visible to Linux) |
| GPU | Mali-G52 (arch 7.4.0, r1p0), devfreq 200-800 MHz |
| Storage | 32 GB eMMC with the stock Android, one microSD slot |

The CPU runs the kernel's default `performance` governor. On battery, `schedutil` drew 139 mW less at Steam's home
screen (8 alternating 100 s pairs, standard error 20 mW), but in Balatro it saved nothing (4.42 W against 4.34 W) and
lowered the 1 % low from 24.2 to 22.9 fps (4 alternating 40 s pairs), so it is not used.

## Displays and touch

Two 640x480 MIPI-DSI panels on separate DSI controllers (`dsi@fe060000`, `dsi@fe070000`), both on DRM
`card0` as `DSI-1` and `DSI-2`. ROCKNIX uses `DSI-2` as its main screen.

Each panel has its own Goodix touchscreen (`0416:038f`), on I2C buses `fe5c0000` and `fe5e0000`.

Each panel's backlight is a `pwm-backlight` on a 25 kHz PWM (`fe700000` and `fe700010`) with a 24 MHz clock, so one
tick is 41.7 ns (0.167 % duty) and the duty cannot be finer. The device tree gives both a table of 1601 levels
(`max_brightness` 1600) that follows CIE 1931 lightness from 0.7 % duty (4 ticks) to 100 %
([0005](patches/0005-dts-rg-ds-backlight-levels-that-start-at-a-visible-duty.patch)). Level 0 switches the backlight
off. Without a table the kernel builds one that starts at 0 % duty and has 1666 levels. Steam writes its slider
linearly into the level, and its saved lowest setting of 0.01 (level 16 of 1666) was 0 ns of duty: both screens stayed
black. Duty at the PWM, read from `/sys/kernel/debug/pwm` on 2026-12-04:

| Level | Default table (1666 levels) | New table (1600 levels) |
| --- | --- | --- |
| 16, Steam's 0.01 | 0 ns | 167 ns (0.7 %) |
| 179 | 292 ns (1.2 %) | 542 ns (2.2 %) |
| Maximum | 25000 ns | 25000 ns |

The new table also gave 167 ns at levels 1 to 16, 209 ns at 32, 292 ns at 80 (5 %, where the bottom screen app's slider
used to stop), 5292 ns at 800 and 0 ns at level 0. The default table gave 125 ns at level 100.

## Controls

The built-in controls are several kernel input devices: `adc-joystick` (both sticks), `gpio-keys-control`
(buttons), `adc-keys-home`, `adc-keys-play`, `gpio-keys-volume`, `rk805 pwrkey`, a lid sensor
(`gpio-keys-hall`) and `pwm-vibrator`. ROCKNIX merges them through InputPlumber into one virtual
DualSense. DuoDeck merges them into a virtual Steam Deck controller instead, a USB device on `vhci_hcd` that Steam
reads through hidraw. `hid-generic` drives it: `hid-steam` is blacklisted, because it removed and re-added its evdev
nodes each time Steam opened or closed the hidraw node, and Steam's joystick scan crashed now and then on that.

The stick ADC reads high when pushed up, so the device tree reverses both Y ranges
([0001](patches/0001-dts-rg-ds-invert-stick-y.patch)). Mainline adc-joystick inverted each axis around the range of
the axis with the channel's index instead of its own, which turned left Y into its negative
([0002](patches/0002-input-adc-joystick-invert-around-the-axis-own-range.patch)). Each unit's sticks rest off
centre (5-17 % on the first unit) and reach unevenly, and the RG DS stores no factory calibration, so Steam's own
joystick calibration (shown only for the original Steam Controller) cannot fix it. **Calibrate sticks** on the bottom
screen's Controls page runs `duodeck-stick-calibrate` once per unit. It records each axis's rest and ends, and the edge's
radius in 64 directions, in `/etc/inputplumber/calibration/adc-joystick`. InputPlumber
([0007](../../packages/inputplumber/README.md)) maps rest to centre and each end to full deflection, and scales each
position along its direction so that the edge lands on the unit circle: a stick held anywhere against its edge reports
full deflection, never more, and the inner range stays linear. Ends and edge sit 6 standard deviations of the rest
noise inside the farthest values seen. The file stays across reboots and InputPlumber reads it whenever it opens the
sticks and whenever the file changes. The tool's own live readings are the kernel's, before any calibration; the Controls page's stick test shows what
InputPlumber sends to Steam.

The stick ADC is noisy: at rest the raw values have a standard deviation of 2.3-5.1 counts per axis (of about 400 each
way), and left X jumps 12 counts up in 6.5 % of the 4 ms samples. The device tree's `abs-fuzz` of 32 hid that in the
kernel, which drops changes under 16 counts and averages larger ones against the last value it reported, so a stick
rolled slowly along its edge moved in steps and stalled. `71-duodeck-sticks.rules` sets the fuzz to 0, and InputPlumber
filters each stick instead: a 1€ filter on its 2D position, smoothing hard at rest and less as it moves faster, and no
report until the position has moved 0.4 % of full deflection (`sticks` in `50-anbernic_rg_ds.yaml`).

The kernel polls the sticks and the home key every 4 ms, a Steam Deck's 250 Hz
([0003](patches/0003-dts-rg-ds-poll-sticks-at-250-hz-and-top-backlight-first.patch)). input-poller used delayed work,
which at HZ=250 cannot run more often than every 8 ms; it now polls on an hrtimer
([0004](patches/0004-input-poller-poll-on-an-hrtimer.patch)). Measured on 2026-12-03, Steam at home, with the axes'
fuzz set to 0 so that ADC noise stands in for a moving stick:

| | Delayed work, 8 ms | hrtimer, 4 ms |
| --- | --- | --- |
| Stick reports reaching Steam's hidraw node | 114/s of 125 polls | 250/s of 250 polls |
| Poll spacing, median (p99) | 8.0 ms (12.2-12.4) | 4.0 ms (4.6) |
| Poll to Deck report, median (p99) | 0.48 ms (1.3-2.1) | 0.42 ms (1.1-1.5) |
| Mean time from a stick change to Steam (half a period, the conversions, the report) | about 4.9 ms | about 2.9 ms |
| Poll work, CPU | 1.3 % of a core | 2.4-2.5 % |
| InputPlumber while the stick moves | 4.5 % of a core | 8.5-8.6 % |
| Steam while the stick moves, over its idle | +0.1-0.9 % of a core | +2.1-2.2 % |
| Timer interrupts at rest | 1700-2100/s | 3240/s |

The values read at rest did not change (mean and spread per axis within 0.7 raw). Another input written in while the
sticks report at 250 Hz reached the Deck report after 0.41 ms median, 0.50 ms with the sticks still. `CONFIG_HZ=1000`
with the old poller also reaches 4 ms (poll-interval 3), but its polls follow the tick (244 reports/s, p99 spacing 5.9
ms, p99 poll to report 3.0 ms) and it costs the whole system: 710 more timer interrupts per second at rest and 1.5 %
(four threads) to 8 % (one thread) less `stress-ng` matrix throughput. On battery at Steam's home screen (2.22 W),
polling every 4 ms drew 40 mW more than no polling at all (10 alternating 100 s pairs, standard error 10 mW); the step
from 8 ms is about half of that. The interval can't be raised at runtime: sysfs caps it at the device tree's value.

When Steam crashes, `duodeck-steam` starts it again inside the session. The crashed Steam's web helper keeps running
for about 10 s after the crash. A Steam started in that time fails to launch its own web helper until the old one is
gone. Its home screen then ignored the controller in 9 of 20 crash restarts, for as long as it was tested (50 s),
although Steam read every press from the virtual Deck. Session restarts stop every process first and never showed
it. `duodeck-steam` now stops a web helper left by the last Steam before it starts a new one: 0 of 12 crash restarts
lost the controller, and start-up and `duodeck-steam-restart` still work.

The bottom touch panel can stand in for the Deck's two trackpads: while the bottom-screen app's Trackpads page is
shown, a helper turns touches on its two pads into a uinput touchscreen, `DuoDeck Touchpads`, which InputPlumber
(patched, [packages/inputplumber](../../packages/inputplumber/README.md)) takes as a fifth source and passes to the
Deck's trackpads. The capability map `duodeck_touchpads.yaml` turns its `BTN_0` and `BTN_1` into the pads' clicks. See
[docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads).

## Other hardware

- Audio: RK817 codec (ALSA card `rk817_ext`).
- Wi-Fi: Realtek RTL8821CS on SDIO (`rtw88_8821cs`).
- Sleep: the kernel offers `s2idle` and `deep`. Steam's Sleep, idle sleep and closing the lid suspend with `s2idle`
  (`/etc/systemd/sleep.conf.d/50-duodeck.conf`); opening the lid or the power key wakes it (both are wakeup sources).
  Before sleeping, InputPlumber unplugs its virtual Steam Deck pad (`inputplumber-suspend.service`): the USB/IP host
  `vhci_hcd` refuses to suspend while a device is attached (`-EBUSY`, "We have 1 active connection"). `deep` does not
  come back: on 2026-11-30 a `deep` suspend with a 20 s RTC alarm stayed asleep through the alarm and a power key
  press, and the device had to be powered off by holding the power key. The kernel has no RAM console (pstore without
  `PSTORE_RAM`), so the hang point is not known. `s2idle` on the device itself is not verified yet.
  The sleep hook (`/usr/lib/systemd/system-sleep/duodeck`) unbinds the SDIO Wi-Fi chip before the sleep and binds it
  again after (`duodeck-sleep-wifi`, retried), and after a sleep that Steam started tells Steam's UI that the system
  resumed (`steam-ui-resume`, `SuspendResumeStore.InitiateResume()` over steam-effects' DevTools relay); without that
  Steam stays on its "going to sleep" video with the game frozen. The 3 min `WatchdogSec` of systemd's own services is
  off (`10-duodeck-no-watchdog.conf`): the monotonic clock runs through an s2idle sleep, so a longer sleep would get
  them killed on the wake. The SoC watchdog (`RuntimeWatchdogSec=40s`, `dw_wdt`) does not fire during a sleep: its
  suspend callback gates `tclk_wdt_ns` and `pclk_wdt_ns`, which have no other user, and the 50 min `deep` hang above
  did not reset the device. `duodeck-sleep status` lists the wake sources; `duodeck-sleep test [secs]` sleeps with an
  RTC alarm as the fallback and prints what woke the device (needs someone at the device).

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

## DuoDeck image

Checked on 2026-11-26 on the first boot from a 64 GB card (61.9 GB), built from commit `52c9b02`.

### What it is made of

- Kernel: kernel.org 7.2.11 as `7.2.11-duodeck`, with the patches, config, device tree and panel driver of
  ROCKNIX commit `cefc143` (the 20261101 release) and [kernel.config](kernel.config) on top. No initramfs.
  The built device tree is byte-identical to the one on the ROCKNIX 20261101 card. Arm's out-of-tree
  `mali_kbase` module is not built.
- Bootloader: sectors 64-32767 of ROCKNIX's `RK3566 Specific` 20261101 image, the U-Boot it uses when
  `extlinux.conf` names a device tree.
- Userspace: Arch Linux ARM with systemd 262.2, Mesa 26.3.1 (`vulkan-panfrost` included).
- Card layout: GPT, 256 MiB FAT boot partition at 16 MiB, then the ext4 root.
- Network: see [Network](#network).

### Verified

| | |
|---|---|
| Boot | `systemd-analyze`: 2.8 s kernel, 7.0 s userspace. No failed units. A login prompt showed on both screens. |
| SSH | Over Wi-Fi (`rtw88_8821cs`, firmware 24.11.0), key login. No `rtw88` errors in the first two minutes. |
| Kernel options | In `/proc/config.gz`: `USER_NS`, `HIDRAW`, `UHID`, `ZSWAP`, `DAMON`, `DAMON_RECLAIM`, `DAMON_LRU_SORT`, `ZRAM_TRACK_ENTRY_ACTIME` and Landlock built in; `HID_STEAM`, `USBIP_CORE`, `USBIP_VHCI_HCD`, `DRM_PANFROST` and `ZRAM` as modules; `KEXEC` off. |
| GPU | `panfrost` 1.6.0 bound to `fde60000.gpu` (`mali-g52 id 0x7402`), `card1` and `renderD128`. devfreq offers 200-800 MHz. |
| Displays | `rockchip-drm` on `card0`; `DSI-1` and `DSI-2` connected at 640x480. |
| Memory | 179 MiB used about two minutes after boot; 1.5 GiB zstd zram swap. |
| Storage | The root partition and filesystem grew to 57 GB on first boot. The card is `mmcblk1`, the eMMC `mmcblk0`. |
| Devices | Both touchscreens, the stick, button, key, lid, power and vibrator input devices and the `rk817_ext` sound card are present. |

Not tested: GPU rendering, touch and button input, audio output, suspend, a second boot.

### Network

NetworkManager manages Wi-Fi through iwd (`/etc/NetworkManager/conf.d/duodeck.conf`); systemd-networkd keeps wired
interfaces (`20-dhcp.network` matches `Type=ether`, NetworkManager leaves `type:ethernet` unmanaged); systemd-resolved
does DNS and mDNS, so `duodeck.local` still answers. `duodeck-wifi.service` still turns `/boot/wifi.txt` into an iwd
network on first boot and NetworkManager mirrors iwd's known networks. NetworkManager's connectivity check
(`ping.archlinux.org`) is off.

Steam asks NetworkManager for the connection state and waits 10 s at login when it finds none. Measured on 2026-11-27
(`NetworkManager` 1.58.1, three `duodeck-steam-restart` runs each, seconds from "Starting login"):

| | Wait for network | To logon | To the home screen |
|---|---|---|---|
| Without NetworkManager | 10 s timeout | 14.3 to 15.6 | 25.0 to 28.8 |
| NetworkManager, connectivity check on | none | 6.8 to 6.9 | 17.0 to 20.7 |
| NetworkManager, connectivity check off | none | 5.7 to 6.9 | 17.6 to 21.0 |

Costs: NetworkManager uses about 37 MB resident (23 MB PSS) and adds 1 to 2 s to userspace boot time. DHCP uses
NetworkManager's own client, so the lease address changes once after the switch. During
DuoDeck's sleep NetworkManager takes Wi-Fi down (logind's sleep signal) and brings it back about 4 s after the wake
press, so SSH is not reachable while the device sleeps. DuoDeck keeps this: the radio uses no power while asleep, and
Steam is back online seconds after the wake.

### Desktop mode

Steam's "Switch to Desktop" opens a labwc desktop on both screens (the top screen, `DSI-2`, above the bottom one,
`DSI-1`, as one 640x960 area) and "Return to Gaming" starts Steam again; see [docs/desktop.md](../../docs/desktop.md).
Checked on 2026-12-01:

| | |
|---|---|
| Touch | The two Goodix panels share one device name, so `touch-proxy` re-emits each as its own uinput device and labwc maps those to the two screens. Checked with two uinput replicas of the panels; which physical panel is `DSI-2` comes from ROCKNIX's calibration rules and was not checked with a finger. |
| Switch | Steam stops in 0.2 to 0.4 s; the labwc compositor is up after 6 to 10 s and the bars after 7 to 11 s (the spread follows other jobs on the device). Back to Steam 34 to 45 s (Steam's own start is 29 to 33 s of that). |
| Memory | MemAvailable 1.4 to 1.6 GB with Steam, 2.2 to 2.3 GB on the desktop. labwc 81 MB, waybar 63 MB, squeekboard 47 MB resident. |
| Image | 42 packages, 16.6 MiB to download, about 82 MiB installed. |
