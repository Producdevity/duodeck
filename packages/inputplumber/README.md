# InputPlumber with trackpads from a touchscreen

Arch's InputPlumber 0.85.0 with three patches. The first two let the bottom screen's Trackpads page
([docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads)) drive the two trackpads of the Steam Deck controller that
InputPlumber presents to Steam, without a second controller. The third cuts its idle cost.

| Patch | Why |
| --- | --- |
| `0001` reports touches as touchpads | A touchscreen source normally sends touchscreen motion, which the Deck target ignores. With the source option `touchscreen.touchpads` (a list of `LeftPad`, `RightPad`, `CenterPad`), the touch in slot N moves the pad named by entry N instead, and touches in other slots are dropped. |
| `0002` manages the `DuoDeck Touchpads` device | InputPlumber skips virtual input devices unless their name is on a list. The page's helper creates its device through uinput. |
| `0003` waits on idle evdev devices | Each source reads its device every 2.5 ms, input or not. After 1 s without input, a gamepad, keyboard or touchscreen source now waits in `poll()` on the device for up to 16 ms instead of sleeping, so it wakes at once on input and still handles commands such as force feedback within 16 ms. Sources with scheduled events, and other source types, keep the fixed interval. |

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

## Restarting InputPlumber

InputPlumber un-hides its source devices when it stops. Steam used to open the raw buttons during a restart as a second,
generic controller and keep it, and every game launch then waited on a controller notice until Steam restarted.
`devices/anbernic-rg-ds/overlay/etc/udev/rules.d/72-duodeck-raw-input.rules` makes those devices root-only. On the RG DS,
with the rule in place since InputPlumber started, a restart under a running Steam left no raw node readable by the
`steam` user, and Steam reopened only the virtual Deck controller.
