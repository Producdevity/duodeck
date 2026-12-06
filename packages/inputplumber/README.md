# InputPlumber with trackpads from a touchscreen

Arch's InputPlumber 0.85.0 with sixteen patches. The first two let the bottom screen's Trackpads page
([docs/bottom-screen.md](../../docs/bottom-screen.md#trackpads)) drive the two trackpads of the Steam Deck controller that
InputPlumber presents to Steam, without a second controller. `0003`-`0005` and `0008`-`0011` cut its CPU cost, `0006`
lets SDL programs use the controller, `0007` calibrates and filters the sticks, `0012` turns two buttons pressed
together into a keyboard key, `0013`-`0014` let the bottom screen's stick test hold the controls from Steam, `0015` applies Steam's haptics
switch, and `0016` reloads the stick calibration without a restart.

| Patch | Why |
| --- | --- |
| `0001` reports touches as touchpads | A touchscreen source normally sends touchscreen motion, which the Deck target ignores. With the source option `touchscreen.touchpads` (a list of `LeftPad`, `RightPad`, `CenterPad`), the touch in slot N moves the pad named by entry N instead, and touches in other slots are dropped. |
| `0002` manages the `DuoDeck Touchpads` device | InputPlumber skips virtual input devices unless their name is on a list. The page's helper creates its device through uinput. |
| `0003` waits on idle evdev devices | Each source reads its device every 2.5 ms, input or not. After 1 s without input, a gamepad, keyboard or touchscreen source now waits in `poll()` on the device for up to 16 ms instead of sleeping, so it wakes at once on input and still handles commands such as force feedback within 16 ms. Sources with scheduled events, and other source types, keep the fixed interval. |
| `0004` leaves idle IN transfers unanswered | The Deck target took one USB transfer per 4 ms poll and answered the mouse and keyboard endpoints with empty data, which the host resubmits at once. It now takes all queued transfers each poll, leaves mouse and keyboard IN transfers unanswered (a real device NAKs them), and holds the controller transfer until its state changes or 16 ms pass. |
| `0005` (virtual-usb-rs, pinned commit) reports unlinked transfers | A held transfer can be cancelled by the host, for example when Steam closes the device. vhci-hcd detaches the device if it gets a reply to a cancelled transfer, so `take_unlinked()` tells the target which held transfers to drop. The build points Cargo at the patched copy. |
| `0006` (virtual-usb-rs) acknowledges OUT transfers with their length | Every OUT transfer, a feature report among them, was acknowledged as 0 bytes sent, so `HIDIOCSFEATURE` returned 0. SDL's Steam Deck driver needs the full 65 bytes when it turns the controller's mouse emulation off, and otherwise leaves the controller unopened. LÖVE programs such as the first-start setup screen then saw no controller. |
| `0007` stick calibration, noise filter and a round edge | A gamepad source whose config has a `sticks` entry processes its sticks before translation. `/etc/inputplumber/calibration/<device name>`, if present, gives each axis's rest and ends (`axis <code> <low> <rest> <high>`) and the edge's radius in n directions (`gate <x code> <y code> <radius>...`): each side of rest is scaled by its own end, and a position is scaled along its direction so the edge lands on the unit circle. A 1€ filter on each stick's 2D position, its cutoff rising with speed, smooths the ADC noise, and a position is reported only once it moves `min_change` from the last one. |
| `0008` sources wait on input and commands | A source still woke every 2.5 ms while it had input and every 16 ms while idle, to look for commands. Each command now also signals an eventfd, and a source with a device fd waits on both without a timeout. |
| `0009` target devices can wait for events | Every target driver woke at its poll rate: 4 ms for the Deck, 8 ms for the D-Bus target that always exists. A target can now ask to be polled only on a command, a readable fd or a deadline. The D-Bus target wakes only for commands. |
| `0010` the Deck target polls on USB transfers and input | It waits on the virtual USB socket and on input. A change answers the held controller transfer at once; an unchanged state is reported once a second instead of every 16 ms. Queued chord events keep the 4 ms poll. |
| `0011` (virtual-usb-rs) reads and writes the socket directly | Each USB/IP command passed through a reader thread and a channel, and each reply through a channel and a writer thread. `read()` now parses the non-blocking socket itself, `as_raw_fd()` lets the target wait on it, and a reply is one write. |
| `0012` a two-button chord that delays no release | The device option `hold_chord` (`buttons`, `window_ms`, `active_while`) turns two gamepad buttons pressed within `window_ms` into a keyboard key, and neither of the two reaches the targets. `active_while` is a file holding `<pid> <key name>` (such as `1234 KeyF1`); the chord is active only while that process runs and sends that key. The first press of either button waits up to `window_ms`; if the button goes up first, the press is written at once and the release 16 ms later, so a target that acts on the release (Steam's menu and Quick Access) sees it at most 16 ms later than without the chord. Other buttons flush a held press first. |
| `0013` the D-Bus target emits stick positions | While a device is intercepted, a client saw its sticks only as directions (`ui_up` and so on). The D-Bus target now also emits `left_stick_x`, `left_stick_y`, `right_stick_x` and `right_stick_y` as `InputEvent` signals, -1..1 with y positive down. |
| `0014` an intercept ends when its client leaves the bus | A client that set `InterceptMode` and then crashed left the gamepad captured. The interface remembers who set a non-zero mode and sets it back to None when that bus name goes away, unless someone else has set it since. A command that sets the mode and exits ends it at once. |
| `0015` the Deck target stops haptic pulses while Steam Haptics is off | Steam sends the same pulses (`0x8F`, gain 2) whether the switch is on or off and writes no `0x87` register for it. It signals the switch with a `0xDC` report, `0xDC 0x02 0x01 mode`, mode 2 for on and 0 for off, and sends it again whenever the controller connects. The target ignored it, so every trackpad pulse reached the motor with the switch off. It now drops `0xEA` and `0x8F` while the last mode written is 0. Game rumble (`0xEB`, `0xEC`) is unchanged. Measured on the device with the quick access and Steam menus, four button presses: 4 pulses (about 220 ms of motor) with the switch on, 0 with it off and 0 after an InputPlumber restart with it off; a `0xEB` rumble still ran the motor with the switch off. |
| `0016` the stick calibration is reloaded when its file changes | The calibration was read once, when the source opened the sticks, so `duodeck-stick-calibrate` restarted InputPlumber, which released the controls for the 1.6 s the bottom screen needed to hold them again. The gamepad source now watches `/etc/inputplumber/calibration` with inotify, through one epoll fd that also covers the device, and reloads its file for each stick when it is written, replaced or removed. |

The stock 0.85.0 offers no other way: D-Bus `SendEvent` takes no touch values and asks polkit on every call, a
capability map cannot carry a touch position, and a second virtual controller would show Steam another gamepad.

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

`0003`, no game running, Steam at home: InputPlumber's CPU went from 5.9% to 4.5-5.5% of one core and context switches
from about 2750 to about 1430 per second. A button press reached the Deck report after 1.5 ms median (max 9.2) instead
of 3.8 ms (max 10.7) after 2 s idle. The rest of the idle cost is the Deck target, which serves Steam's USB polling
every 4 ms (about 84 reports/s).

`0004` and `0005`: CPU from 3.7-3.8% to 3.1-3.4%, context switches from about 1375 to about 870 per second, idle Deck
reports from 83-85 to 54 per second, and a press reached the Deck report after 0.7-0.8 ms median (max 5.3) instead of
1.2-1.5 ms (max 9.8). After a Steam restart, which closes and reopens the controller, the device stayed attached; the
kernel logs `urb->status -104` for the cancelled transfers and no disconnect.

`0006`: a 65-byte feature report written to the controller's hidraw node returns 65 (it returned 0 before). The
first-start setup screen lists one controller, `Steam Deck`, and the D-pad, A, B, X, Y and Start drive its pages. Steam
moves its focus on a D-pad press.

`0008`-`0011`, Steam at home, sticks polled every 8 ms, 1.5 against 1.6 in one run:

| | 1.5 | 1.6 |
| --- | --- | --- |
| Idle: InputPlumber CPU, context switches | 3.8% of a core, about 925/s | 0.0-0.15%, 4-7/s |
| Idle: controller reports | 54/s | 1/s |
| Stick moving, 125 samples/s of four axes: CPU | 7.3-7.5% (147-151 µs per axis event) | 5.3-5.5% (105-111 µs) |
| Stick moving: context switches | about 1770/s | about 550/s |
| Stick moving: report interval | 7.7 ms median, 10th-90th percentile 7.6-9.2, max 20 | 8.0 ms, 7.8-8.2, max 9.7-15 |

Each sample reaches Steam as one report as soon as it is read. After a Steam restart the controller stayed attached
(`urb->status -104` for the cancelled transfers, no disconnect), and Steam + left stick still sets the brightness.

`0007`, Steam at home, sticks untouched for 30 s, 1.7 (kernel fuzz 32, no filter) against 1.8 (fuzz 0 through
`71-duodeck-sticks.rules`, the filter in `50-anbernic_rg_ds.yaml`):

| | 1.7, fuzz 32 | 1.8, fuzz 0 and the filter |
| --- | --- | --- |
| Kernel stick events | none (the input core held every change) | 331/s |
| Deck reports | 1/s | 8/s |
| InputPlumber CPU, context switches | 1.4% of a core, 164/s | 2.4%, 421/s |
| Reported position at rest, sd (span) of full deflection | 0 (frozen) | left 0.38% (2.1%), right 0.14% (0.7%) |

With fuzz 0 and no filter the same rest cost 9.2% and 1101 context switches per second, and sent 220 reports/s. The
fuzz hid the noise by freezing the stick at rest and moving it in steps of up to 16 counts (4% of full deflection) when it
moved; simulated on the recorded noise, a slow roll along the edge wobbled 1.52% in radius with the fuzz and 0.38% with
the filter, which lags 4.4 ms there. The edge calibration was checked in simulation (calibration tool, file and
`stick.rs` end to end, edges from round to rounded-square): a stick held against its edge reports 0.982-1.000 of full
deflection in every direction, never more.

`0013` and `0014`, with the bottom screen's `sticks.lua` run as the steam user: the hold took 0.08-0.13 s, the sticks
arrived as D-Bus signals (13/s at rest), and the Deck controller sent Steam only centred sticks once a second until the
release. When the client exited still holding, or a raw sd-bus client set the mode and exited, the mode was None again
within 0.5 s. After an InputPlumber restart during the hold the client held it again 1.6 s after the restart began. The
`nobody` user was refused.

## Restarting InputPlumber

InputPlumber un-hides its source devices when it stops. Steam used to open the raw buttons during a restart as a second,
generic controller and keep it, and every game launch then waited on a controller notice until Steam restarted.
`devices/anbernic-rg-ds/overlay/etc/udev/rules.d/72-duodeck-raw-input.rules` makes those devices root-only. On the RG DS,
with the rule in place since InputPlumber started, a restart under a running Steam left no raw node readable by the
`steam` user, and Steam reopened only the virtual Deck controller.
