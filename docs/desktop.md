# Desktop mode

Steam's "Switch to Desktop" opens a [labwc](https://labwc.github.io) desktop on both screens, and "Return to Gaming" goes
back to Steam. The desktop is for files, a terminal and other Linux programs; games stay in Steam.

Measured on the RG DS (labwc 0.20.3, wlroots 0.20.2), with touch and keyboards driven through uinput:

- Switch to desktop: Steam stops in 0.2-0.4 s, labwc is up after 6-10 s, bars after 7-11 s.
- Return to Gaming: the desktop stops in 0.2 s and Steam reaches its home screen in 34-45 s (its own start is 29-33 s).
- Memory: MemAvailable 1.4-1.6 GB with Steam, 2.1-2.3 GB on the desktop (labwc 81 MB, waybar 63 MB, squeekboard 47 MB).
- Image size: 42 packages, 16.6 MiB to download, about 82 MiB installed.

## What is in it

| | |
|---|---|
| Compositor | labwc (wlroots), GPU rendering through Panfrost |
| Bars | waybar on each screen. Top (`DSI-2`): Apps, windows on that screen, battery, clock. Bottom (`DSI-1`): Apps, Files, Term, Keys, its windows, Gaming |
| Programs | pcmanfm-qt (files), foot (terminal), fuzzel (launcher), grim (screenshots) |
| On-screen keyboard | squeekboard ([below](#on-screen-keyboard)); the Keys button and the menu show and hide it by hand |
| Windows | open maximised on the top screen, whichever screen the tap came from |
| Layout | one 640x960 area: the top screen above the bottom one |

Config is in `/etc/xdg/labwc`, `/etc/xdg/waybar`, `/etc/xdg/foot` and `/etc/xdg/fuzzel`; the same file in the steam user's
`~/.config` wins. A tap on an empty part of the desktop opens the menu (Applications, Files, Terminal, Keyboard, Return to
Gaming, Reboot, Power off). fuzzel has no touch Escape: close it with the Apps button.

The panels report 81 mm for 640 pixels (200 dpi), so programs that scale by DPI draw twice as large; `fuzzel.ini` turns
that off, and the foot and waybar configurations are set for 200 dpi.

## Windows and screens

A window rule in `rc.xml` puts every new window on the top screen and maximises it. To move one, tap the icon at the left
of its title bar and choose "To bottom screen" or "To top screen", or press `Super+Down` / `Super+Up` (`MoveToOutput`).
The window keeps its maximised state.

## On-screen keyboard

squeekboard opens by itself when a text field gets focus (foot, pcmanfm-qt's path bar and fuzzel ask through
text-input-v3) and hides when focus leaves, but only when no external keyboard is connected. The RG DS always has a
keyboard as far as squeekboard can tell (InputPlumber's virtual one), so `osk-policy`
(`/usr/lib/duodeck/desktop/osk-policy`, started by labwc's autostart) sets
`org.gnome.desktop.a11y.applications screen-keyboard-enabled`: `true` shows the keyboard on focus, `false` leaves it to
the hardware keyboard. Every 2 s it reads `/proc/bus/input/devices`; a device is an external keyboard when it is on the
USB or Bluetooth bus, has letter keys and its name has no InputPlumber, DuoDeck or Steam in it. The Keys button runs
`osk-toggle` and works either way.

## Switching

`steamos-session-select` (`/usr/lib/duodeck/steam-shims`) is what Steam calls for "Switch to Desktop" (`plasma`) and the
desktop for "Return to Gaming" (`gamescope`). It starts one of two conflicting system units:

- `duodeck-desktop@labwc.service` runs `session-labwc` as `steam` in its own logind session on tty1.
- `steam-session.service` starts Steam.

`steam` may start only these two units (`/etc/polkit-1/rules.d/50-duodeck-session.rules`). If the desktop fails or labwc
ends by itself (crash, or Exit in a menu), Steam starts again, so the screens are never left black.

The desktop is never enabled, so a reboot starts Steam, as on SteamOS. For desktop at boot set `BOOT_SESSION=desktop` in
`/etc/duodeck/session.conf`; "Return to Gaming" then starts Steam until the next boot (`steam-session.service` checks
once per boot with `boot-session`, an `ExecCondition`).

### Select at power-on

Holding Select while the device starts (checked about 10 s after the kernel starts) starts the desktop for that boot,
whatever `BOOT_SESSION` says: the way out of a Steam that does not start, with no computer. `boot-hotkey` reads the pad's
own buttons (`gpio-keys-control`, an `EVIOCGKEY` read, so InputPlumber's grab does not hide it) once when
`steam-session.service` starts and, if Select is down, again for a second; a shorter press or any other button changes
nothing. `BOOT_HOTKEY=0` turns it off. Adapted from Armada's boot hotkeys; `tests/boot-hotkey-test.py` runs its decisions
on the build host.

## Touch

Both Goodix panels report the same name, vendor and product, and labwc maps a touchscreen by name. While the desktop runs,
`duodeck-desktop-touch.service` (`touch-proxy`) grabs each panel listed in `/etc/duodeck/touch-panels` and repeats its
events on a uinput device named `DuoDeck Touch DSI-2` or `DuoDeck Touch DSI-1`, which `rc.xml` maps to the screens.
Gaming mode does not use it (gamescope reads the panels). Touches act as mouse clicks (`mouseEmulation`).

## Pad

The desktop gives the controller to InputPlumber as a mouse and keyboard (`/usr/lib/duodeck/desktop/controller`, profile
`/usr/share/inputplumber/profiles/duodeck-desktop.yaml`); the Deck gamepad returns when the desktop ends.

| Pad | Does |
|---|---|
| Left stick | Moves the pointer |
| R2, L2 | Left click, right click |
| R1, L1 | Scroll up, scroll down |
| D-pad | Arrow keys |
| A, B | Enter, Escape |
| X, Y | Backspace, Tab |
| Guide, Start | F12, which opens fuzzel |

R1 and L1 also send a horizontal scroll step (InputPlumber's wheel target); no program in the image scrolls sideways
because of it.

## The bottom screen

The desktop owns both screens. The companion app runs inside gamescope, so it is not running; the bottom screen is a second
desktop screen with its own bar.

## Limits

- Which panel is `DSI-2`: `/etc/duodeck/touch-panels` came from ROCKNIX's calibration rules and was checked with uinput
  replicas, not a finger. If a tap lands on the other screen, swap the two paths in that file and restart the desktop.
- The pad was checked through the kernel's input devices, not with a thumb. The pointer speed (600 px/s at full
  deflection) is a guess.
- Reboot and Power off in the root menu (`systemctl` as `steam`) were not pressed on the device.
- A Bluetooth keyboard was not tried (the check is the same as USB, bus `0005`; USB was tested with a uinput keyboard).
- Select at power-on was checked with a uinput stand-in for the pad (held 1.3 s starts the desktop, labwc up 15 s later;
  Return to Gaming brings Steam back in 15 s) and `BOOT_SESSION=desktop` by simulation (`steam-session` started by hand,
  ends in the desktop after 5.8 s), not with a reboot.

## Not in the image

Firefox: a start took 13 s cold and 9 s warm, it used 430-470 MiB, and scrolling had a 95th-percentile frame time over
110 ms (labwc, KDE and sway alike). `pacman -S firefox` installs it.
