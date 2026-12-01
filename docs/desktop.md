# Desktop mode

Steam's "Switch to Desktop" opens a [labwc](https://labwc.github.io) desktop on both screens, and "Return to Gaming"
goes back to Steam. The desktop is for files, a terminal and other Linux programs; games stay in Steam.

## Status

Checked on the RG DS on 2026-12-01 (labwc 0.20.3, wlroots 0.20.2). Touch and keyboards were driven with uinput
devices and the pad by writing events to its own input devices, and screenshots of both screens were taken and checked.

| | |
|---|---|
| Switch to the desktop | The steam user runs `steamos-session-select desktop` (what Steam's menu runs). Steam stops in 0.2 to 0.4 s, labwc is up after 6 to 10 s, the bars after 7 to 11 s, and the CPU is quiet (three seconds under 25 %) after 11 to 15 s. The spread follows what other jobs were running on the device. |
| Return to Gaming | The shim as the steam user. The desktop stops in 0.2 s without a forced stop, and Steam reaches its home screen in 34 to 45 s (its own start is 29 to 33 s of that). |
| Boot into the desktop | `BOOT_SESSION=desktop`: a boot start of `steam-session` ends in the desktop after 5.8 s, with `steam-session` inactive and no failed unit. |
| Both screens | Bars on both screens, a window maximised under the top bar, the on-screen keyboard over the bottom screen without changing the layout. |
| Windows | A program started from the bottom bar opens on the top screen. A window moves to the other screen from the window menu ("To bottom screen") and with `Super+Down` and `Super+Up`. |
| Touch | A tap on each screen reaches that screen (two uinput replicas of the panels through `touch-proxy`). |
| On-screen keyboard | Opens by itself for foot, for the path bar of pcmanfm-qt and for fuzzel; stays away while a USB keyboard is plugged in; comes back within 2 s of unplugging it. The Keys button shows and hides it by hand. |
| Pad | Every mapping in the table under Pad produced the expected event on InputPlumber's mouse and keyboard devices. The Deck gamepad is back after Return to Gaming. |
| Programs | foot, fuzzel, pcmanfm-qt (the file list of `/home/steam`), waybar and squeekboard start and draw. |
| Memory | MemAvailable 1.4 to 1.6 GB with Steam, 2.1 to 2.3 GB on the desktop. labwc uses 81 MB resident, waybar 63 MB and squeekboard 47 MB. |
| Image size | 42 packages: 16.6 MiB to download, about 82 MiB installed (109 MiB more used on the device's root). |

## What is in it

| | |
|---|---|
| Compositor | labwc (wlroots), GPU rendering through Panfrost |
| Bars | waybar on each screen: the top screen (`DSI-2`) has Apps, the windows on that screen, battery and clock; the bottom screen (`DSI-1`) has Apps, Files, Term, Keys, its windows and Gaming |
| Programs | pcmanfm-qt (files), foot (terminal), fuzzel (application launcher), grim (screenshots) |
| On-screen keyboard | squeekboard, shown by itself for a text field when no keyboard is plugged in (see below); the Keys button and the menu show and hide it by hand |
| Windows | open maximised on the top screen, whichever screen the tap came from |
| Layout | one 640x960 area: the top screen above the bottom one |

Files are in `/etc/xdg/labwc`, `/etc/xdg/waybar`, `/etc/xdg/foot` and `/etc/xdg/fuzzel`; the same file in the steam
user's `~/.config` wins. A tap on an empty part of the desktop opens the menu (Applications, Files, Terminal,
Keyboard, Return to Gaming, Reboot, Power off). fuzzel has no touch-friendly Escape: close it with the Apps button
again.

The panels report a size of 81 mm for 640 pixels (200 dpi). Programs that scale by DPI draw twice as large:
`fuzzel.ini` turns that off.

## Windows and screens

The top screen (`DSI-2`) is the main one. A window rule in `rc.xml` puts every new window on it and maximises it, also
when the tap that started the program was on the bottom screen. To move a window:

- tap the icon at the left of its title bar and choose "To bottom screen" or "To top screen";
- `Super+Down` moves the focused window to the bottom screen and `Super+Up` to the top one (`rc.xml`, the labwc action
  `MoveToOutput`).

The moved window keeps its maximised state on the new screen.

## On-screen keyboard

squeekboard opens by itself when a text field gets focus (foot, the path bar of pcmanfm-qt and fuzzel all ask for it
through text-input-v3) and hides when the focus leaves. It does this only when no external keyboard is connected.
squeekboard counts the seat's keyboard, and the RG DS always has one (its buttons, InputPlumber's virtual keyboard), so
`osk-policy` (`/usr/lib/duodeck/desktop/osk-policy`, started by labwc's autostart) tells it through the setting
`org.gnome.desktop.a11y.applications screen-keyboard-enabled`: `true` shows the keyboard on focus, `false` leaves it to the
hardware keyboard. Every 2 s it reads `/proc/bus/input/devices`; a device counts as an external keyboard when it is on
the USB or Bluetooth bus, has the letter keys, and its name has no InputPlumber, DuoDeck or Steam in it. Plugging in or
pairing a keyboard switches the behaviour within 2 s, without a restart. The Keys button runs `osk-toggle` and works
either way.

## Switching

`steamos-session-select` (`/usr/lib/duodeck/steam-shims`) is what Steam calls for "Switch to Desktop" (with `plasma`) and
the desktop calls for "Return to Gaming" (with `gamescope`). It starts one of two system units, and systemd stops the
other because they conflict:

- `duodeck-desktop@labwc.service` starts the desktop. It runs `session-labwc` as the steam user in its own logind
  session on tty1.
- `steam-session.service` starts Steam.

The steam user may start only these two units (`/etc/polkit-1/rules.d/50-duodeck-session.rules`). If the desktop
fails or labwc ends by itself (a crash, or Exit in a menu), Steam starts again, so the screens are never left black.

The desktop is never enabled, so a reboot starts Steam, also when the last session was the desktop, as on SteamOS.
To boot into the desktop set `BOOT_SESSION=desktop` in `/etc/duodeck/session.conf`; "Return to Gaming" then starts
Steam until the next boot. `steam-session.service` checks this once per boot (`boot-session`, an `ExecCondition`).

## Touch

Both Goodix panels report the same name, vendor and product, and labwc maps a touchscreen to a screen by name, so it
cannot tell them apart. While the desktop runs, `duodeck-desktop-touch.service` (`touch-proxy`) grabs each panel listed
in `/etc/duodeck/touch-panels` and repeats its events on a uinput device with the same axes, buttons and properties,
named `DuoDeck Touch DSI-2` and `DuoDeck Touch DSI-1`. `rc.xml` maps those names to their screens. Gaming mode does not
use it: gamescope reads the panels itself. Touches act as mouse clicks (`mouseEmulation`), so a window's title bar
buttons and the menus work by touch.

## Pad

The desktop gives the controller to InputPlumber as a mouse and a keyboard (`/usr/lib/duodeck/desktop/controller`,
profile `/usr/share/inputplumber/profiles/duodeck-desktop.yaml`) and the Deck gamepad comes back when the desktop ends.

| Pad | Does |
|---|---|
| Left stick | Moves the pointer |
| R2, L2 | Left click, right click |
| R1, L1 | Scroll up, scroll down |
| D-pad | Arrow keys |
| A, B | Enter, Escape |
| X, Y | Backspace, Tab |
| Guide, Start | F12, which opens fuzzel |

R1 and L1 send a horizontal scroll step with every vertical one (InputPlumber's wheel target); no program in the image
scrolls sideways because of it.

## The bottom screen

The desktop owns both screens. The companion app (clock, battery, performance, Trackpads) runs inside gamescope, so it
is not running; the bottom screen is a second desktop screen with its own bar.

## Limits

- Which physical panel is `DSI-2`: `/etc/duodeck/touch-panels` was derived from ROCKNIX's calibration rules and
  checked with uinput replicas of the panels, not with a finger. If a tap lands on the other screen, swap the two
  paths in that file and restart the desktop.
- The pad was checked through the kernel's input devices (events written to the pad's evdev nodes reach InputPlumber's
  grab), not with a thumb on the buttons. The pointer speed (600 pixels per second at full deflection) is a guess.
- Reboot and Power off in the root menu run `systemctl reboot` and `systemctl poweroff` as the steam user; they were not
  pressed on the device.
- A keyboard attached over Bluetooth was not tried; the check is the same as for USB (bus `0005`), and USB was tested
  with a uinput keyboard.
- Programs that scale by DPI draw twice as large on these panels (see above); `fuzzel.ini` and the foot and waybar
  configurations are set for it, other programs are not.
- The bottom-screen companion app is not running in the desktop; the desktop owns both screens.
- The desktop is checked from boot only by simulation (`BOOT_SESSION=desktop` with `steam-session` started by hand), not
  with a reboot.

## Not in the image

Firefox: a start took 13 s cold and 9 s warm and used 430-470 MiB, and its scrolling had a 95th-percentile frame time
over 110 ms (measured in labwc, KDE and sway alike), so it is left out. `pacman -S firefox` installs it.
