# DuoDeck

A SteamOS-style Arch Linux ARM for the Anbernic RG DS. Steam's Big Picture runs on the top screen in the Steam
Deck's client mode. The bottom screen runs a small LÖVE app that shows the game being played, performance,
downloads and quick controls, or acts as the Deck's two trackpads.

The RG DS has an RK3568 (four Cortex-A55 cores, Mali-G52), 3 GB of RAM and two 640x480 touchscreens.
[SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) showed that Valve's arm64 Steam client and
lightweight games run on a 1 GB H700 handheld; DuoDeck starts from that work.

## Status

Alpha, and for the RG DS only. There is no release download yet: you build the SD card image yourself. A release
comes after a freshly built image has been flashed and tested from start to finish.

On a development RG DS:

- Steam starts at boot under gamescope and was logged on 50 s after power-on.
- The buttons and sticks show up in Steam as a Steam Deck controller.
- Windows games run with DuoDeck's Proton (Valve's 11.0-3 for ARM64, [patched](packages/duodeck-proton/README.md)): Direct3D 8 and 9 on WineD3D, Direct3D 10 and 11 on DXVK-Sarek. Balatro's main menu runs at about 35 fps with its bloom and CRT effects at the maximum.
- x86 Linux games run under Steam's FEX. VVVVVV runs at 60 fps.
- PortMaster ports and emulators show up in the Steam library.
- Steam's performance overlay and brightness slider work. Sleep and closing the lid suspend with `s2idle`, which is not
  yet verified on the hardware.
- Steam's battery indicator shows the time to full while charging and the time left on battery (`duodeck-vpower` feeds
  Steam's `/run/vpower`).

Steam itself is not in the image: the device downloads Valve's arm64 client on first start. See
[Running games](docs/games.md) for what was tried, [the device notes](devices/anbernic-rg-ds/README.md#duodeck-image) for
what was checked on the hardware, and [Bottom screen](docs/bottom-screen.md) and [PortMaster](docs/portmaster.md) for
those parts.

## Install

[Installing DuoDeck](docs/install.md) explains how to write the image to a microSD card and set up Wi-Fi and Steam. No
image is published yet: the first comes on the [releases page](https://github.com/Producdevity/duodeck/releases) once a
freshly written card has passed that guide from start to finish.

## Build

Verified on an Apple Silicon Mac with Docker. The SD card is erased.

```bash
tools/fetch.sh
tools/build-kernel.sh
tools/build-fex-rootfs.sh
tools/build-rootfs.sh
tools/build-image.sh
tools/flash.sh <disk> <size-in-bytes>
```

`build-image.sh` lets `~/.ssh/id_ed25519.pub` log in as root (set `SSH_KEY` for another key); there are no
passwords. `flash.sh` takes your card's disk name and byte size from `diskutil info`, refuses anything that is
not in a Secure Digital reader or lacks a volume labelled `RGDS` or `DUODECK`, and asks for your Wi-Fi network.
The device then answers as `duodeck.local`. If it does not, `bootlog.txt` on the card's `DUODECK` volume,
written three minutes after boot, shows why.

## Layout

- `devices/<vendor>-<model>/`: everything specific to one handheld. The RG DS is the only device for now;
  [its notes](devices/anbernic-rg-ds/README.md) list the hardware as measured.
- `tools/`: download, build and flash scripts.
- `kernel/`: the containers the kernel and image are built in.
- `rootfs/`: the Arch Linux ARM userspace and the files added to it.
- `fex-rootfs/`: the x86 userspace that Steam's FEX tool runs x86 games in, made from pinned Arch Linux packages.
- `packages/`: packages DuoDeck builds itself.
- `components/`: builds of the FEX and Mesa parts a game can use instead of the stock ones;
  [Components](docs/components.md) explains picking Direct3D layers, FEX, Mesa and Proton per game.

## Credits

- [SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) (now MicroDeck) by
  [xXJSONDeruloXx](https://github.com/xXJSONDeruloXx) (GPL-3.0) showed that Valve's arm64 Steam client runs on a cheap
  handheld, and DuoDeck started from it. The Steam session and installer, the SteamOS helper stubs and the Wi-Fi
  reconnect retry come from there, the composite benchmark (`tools/vkcompbench.c`) and the idle-priority pipeline warm-up in gamescope. Each file taken from it names its origin in its header.
- [DroidDeck](https://github.com/Droid-Deck/DroidDeck) (GPL-3.0): Steam's UI scaling (`duodeck-steam-ui-scale`).
- [ROCKNIX](https://github.com/ROCKNIX/distribution): the kernel configuration and patches, device tree, panel driver
  and bootloader.
- [Armada](https://github.com/armada-os/armada) (GPL-2.0-or-later): the low-battery power-off, the journal and
  core-dump limits, the layout of the host-side tests, the boot-time Select hotkey, the battery time Steam shows, the Mesa patch behind Steam's frame limit for OpenGL games, and parts of the emulator setup (controller shortcuts, settings reset).
- [MangoHud](https://github.com/flightlessmango/MangoHud) (MIT) draws Steam's performance overlay.
- [PortMaster](https://github.com/PortsMaster/PortMaster-GUI) (MIT), [GBA DS](https://github.com/kyannon/gba-ds)
  (GPL-3.0) and [Eden](https://git.eden-emu.dev/eden-emu/eden) (GPL-3.0-or-later) are downloaded on the device, not
  shipped. DuoDeck's PortMaster files follow its knulli and ROCKNIX ones.
- Nintendo DS games run in DraStic by Exophase (closed-source freeware). Its two-screen hook follows
  [SuperDrastic](https://github.com/JorreFog/SuperDrastic) (MIT).
- `packages/` holds patched builds of [gamescope](https://github.com/ValveSoftware/gamescope) and
  [InputPlumber](https://github.com/ShadowBlip/InputPlumber), and builds of Mesa, GTK 2 and Azahar, each under its own
  licence (see its `PKGBUILD`).

[Licences and sources](docs/licenses.md) lists every component in the image and where its source code is.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
