# InputPlumber with trackpads from a touchscreen

Arch's InputPlumber 0.85.0 with two patches. They let the bottom screen's Trackpads page
([docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads)) drive the two trackpads of the Steam Deck controller that
InputPlumber presents to Steam, without a second controller.

| Patch | Why |
| --- | --- |
| `0001` reports touches as touchpads | A touchscreen source normally sends touchscreen motion, which the Deck target ignores. With the source option `touchscreen.touchpads` (a list of `LeftPad`, `RightPad`, `CenterPad`), the touch in slot N moves the pad named by entry N instead, and touches in other slots are dropped. |
| `0002` manages the `DuoDeck Touchpads` device | InputPlumber skips virtual input devices unless their name is on a list. The page's helper creates its device through uinput. |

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

See [docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads).
