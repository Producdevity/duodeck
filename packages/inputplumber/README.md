# InputPlumber with trackpads from a touchscreen

Arch's InputPlumber 0.85.0 with six patches. The first two let the bottom screen's Trackpads page
([docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads)) drive the two trackpads of the Steam Deck controller that
InputPlumber presents to Steam, without a second controller. The next three cut its idle cost, and the last lets SDL
programs use the controller.

| Patch | Why |
| --- | --- |
| `0001` reports touches as touchpads | A touchscreen source normally sends touchscreen motion, which the Deck target ignores. With the source option `touchscreen.touchpads` (a list of `LeftPad`, `RightPad`, `CenterPad`), the touch in slot N moves the pad named by entry N instead, and touches in other slots are dropped. |
| `0002` manages the `DuoDeck Touchpads` device | InputPlumber skips virtual input devices unless their name is on a list. The page's helper creates its device through uinput. |
| `0003` waits on idle evdev devices | Each source reads its device every 2.5 ms, input or not. After 1 s without input, a gamepad, keyboard or touchscreen source now waits in `poll()` on the device for up to 16 ms instead of sleeping, so it wakes at once on input and still handles commands such as force feedback within 16 ms. Sources with scheduled events, and other source types, keep the fixed interval. |
| `0004` leaves idle IN transfers unanswered | The Deck target took one USB transfer per 4 ms poll and answered the mouse and keyboard endpoints with empty data, which the host resubmits at once. It now takes all queued transfers each poll, leaves mouse and keyboard IN transfers unanswered (a real device NAKs them), and holds the controller transfer until its state changes or 16 ms pass. |
| `0005` (virtual-usb-rs, pinned commit) reports unlinked transfers | A held transfer can be cancelled by the host, for example when Steam closes the device. vhci-hcd detaches the device if it gets a reply to a cancelled transfer, so `take_unlinked()` tells the target which held transfers to drop. The build points Cargo at the patched copy. |
| `0006` (virtual-usb-rs) acknowledges OUT transfers with their length | Every OUT transfer, a feature report among them, was acknowledged as 0 bytes sent, so `HIDIOCSFEATURE` returned 0. SDL's Steam Deck driver needs the full 65 bytes when it turns the controller's mouse emulation off, and otherwise leaves the controller unopened. LÖVE programs such as the first-start setup screen then saw no controller. |

Why not the alternatives in stock 0.85.0:

| Option | Problem |
| --- | --- |
| D-Bus `SendEvent` | Takes no touch values, and asks polkit on every call; the `steam` user would need extra rights. |
| A capability map | Its value types (button, trigger, joystick axis, IMU) cannot carry a touch position. |
| A second virtual controller | Steam would see another gamepad. |

The device configuration (`devices/anbernic-rg-ds/overlay/usr/share/inputplumber/devices/50-anbernic_rg_ds.yaml`)
lists `DuoDeck Touchpads` as a fifth source with `touchpads: [LeftPad, RightPad]`. The capability map
`duodeck_touchpads.yaml` beside it turns `BTN_0` and `BTN_1` (`BTN0` and `BTN1` in InputPlumber's names) into the two
pads' clicks, each with full force.

## Build and install

On an arm64 host with Docker:

```bash
packages/inputplumber/build.sh
```

The package lands in `out/packages/`. Install it on the device with `pacman -U`, add `inputplumber` to `IgnorePkg` in
`/etc/pacman.conf` so a repository update does not replace it, and restart `inputplumber.service`.

## Tested on the RG DS

Trackpads: see [docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads).

`0003`, no game running, Steam at home, two 30 s samples per build:

| | 0.85.0-1.1 | 0.85.0-1.2 (`0003`) |
| --- | --- | --- |
| InputPlumber CPU, % of one core | 5.9, 5.9 | 5.5, 4.5 |
| Context switches/s | 2753, 2751 | 1435, 1422 |
| Button press to Deck report after 2 s idle, median (max), 16 presses | 3.8 ms (10.7) | 1.5 ms (9.2) |

All presses arrived in both builds. The rest of the idle cost is the Deck target, which serves Steam's USB polling every
4 ms (about 84 reports/s).

`0004` and `0005`, same setup, 2026-11-29. CPU and context switches: two 30 s samples per build. Latency: a D-pad press
written into the gpio-keys device to the first Deck report that shows it, after 2 s idle, 32 presses per round,
alternating builds:

| | 0.85.0-1.2 | 0.85.0-1.3 (`0004`, `0005`) |
| --- | --- | --- |
| InputPlumber CPU, % of one core | 3.8, 3.7 | 3.4, 3.1 |
| Context switches/s | 1374, 1376 | 882, 865 |
| Deck reports/s, idle | 83-85 | 54 |
| Press to Deck report, median (max) | 1.2 ms (9.0), 1.5 ms (9.8) | 0.7 ms (5.3), 0.8 ms (5.2) |

All presses arrived. After a Steam restart, which closes and reopens the controller, the device stayed attached
(three hidraw nodes) and InputPlumber logged no errors; the kernel logged `urb->status -104` for the cancelled
transfers and no disconnect.

`0006`, 2026-11-29: a 65-byte feature report written to the controller's hidraw node returned 65 (0 before), five
tries out of five. The first-start setup screen listed one controller, `Steam Deck` (none before), and the D-pad, A, B,
X, Y and Start drove its pages. Steam, restarted, moved its focus on a D-pad press.

## Restarting InputPlumber

InputPlumber un-hides its source devices when it stops. Steam used to open the raw buttons during a restart as a second,
generic controller and keep it, and every game launch then waited on a controller notice until Steam restarted.
`devices/anbernic-rg-ds/overlay/etc/udev/rules.d/72-duodeck-raw-input.rules` makes those devices root-only. On the RG DS,
with the rule in place since InputPlumber started, a restart under a running Steam left no raw node readable by the
`steam` user, and Steam reopened only the virtual Deck controller.
