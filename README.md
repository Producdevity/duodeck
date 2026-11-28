# DuoDeck

A SteamOS-style Linux for the Anbernic RG DS. The goal: boot into Steam's Big Picture, run lightweight
Windows games through Proton and FEX, and put the second screen to work.

The RG DS has an RK3568 (four Cortex-A55 cores, Mali-G52), 3 GB of RAM and two 640x480 touchscreens.
[SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) showed that Valve's arm64 Steam client and
lightweight games run on a 1 GB H700 handheld; DuoDeck starts from that work.

## Status

Hardware bring-up, with no release download. An SD card image you build yourself boots Arch Linux ARM on the RG DS
with our kernel, reachable over Wi-Fi SSH. On a development RG DS, Steam starts at boot in the Steam Deck's client
mode under gamescope and was logged on 50 s after power-on. No freshly built image with it has been booted yet.
[The device notes](devices/anbernic-rg-ds/README.md#duodeck-image) say what was checked, and
[Running games](docs/games.md) says which games ran.

## Build and flash

Verified on an Apple Silicon Mac with Docker. The SD card is erased.

```bash
tools/fetch.sh
tools/build-kernel.sh
tools/build-fex-rootfs.sh
tools/build-rootfs.sh
tools/build-image.sh
tools/flash.sh disk5 61891149824
```

`build-image.sh` lets `~/.ssh/id_ed25519.pub` log in as root (set `SSH_KEY` for another key); there are no
passwords. `flash.sh` takes your card's disk name and byte size from `diskutil info`, refuses anything that is
not in a Secure Digital reader or lacks a volume labelled `RGDS` or `DUODECK`, and asks for your Wi-Fi network.
The device then answers as `duodeck.local`. If it does not, `bootlog.txt` on the card's `DUODECK` volume,
written a minute after boot, shows why.

## Layout

- `devices/<vendor>-<model>/`: everything specific to one handheld. The RG DS is the only device for now;
  [its notes](devices/anbernic-rg-ds/README.md) list the hardware as measured.
- `tools/`: download, build and flash scripts.
- `kernel/`: the containers the kernel and image are built in.
- `rootfs/`: the Arch Linux ARM userspace and the files added to it.
- `fex-rootfs/`: the x86 userspace that Steam's FEX tool runs x86 games in, made from pinned Arch Linux packages.
- `packages/`: packages DuoDeck builds itself.

## Credits

DuoDeck builds on [SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) (GPL-3.0) by xXJSONDeruloXx.
Files taken from it keep their original notices. `duodeck-steam-ui-scale` is adapted from
[DroidDeck](https://github.com/Droid-Deck/DroidDeck) (GPL-3.0). The kernel configuration, patches, device tree, panel driver
and bootloader come from [ROCKNIX](https://github.com/ROCKNIX/distribution).
Steam's performance overlay is drawn by [MangoHud](https://github.com/flightlessmango/MangoHud) (MIT), built in
`packages/mangohud`.
[PortMaster](https://github.com/PortsMaster/PortMaster-GUI) (MIT) is not shipped: `duodeck-portmaster` downloads its
release on first start. DuoDeck's `mod_DuoDeck.txt` and `libgl_DuoDeck.txt` follow PortMaster's knulli and ROCKNIX
files (`docs/portmaster.md`).
The low-battery power-off and the journal and core-dump limits are adapted from
[Armada](https://github.com/armada-os/armada) (GPL-2.0-or-later).

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
