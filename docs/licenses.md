# Licences and sources

DuoDeck's own code is under the GNU General Public License v3.0 or later ([LICENSE](../LICENSE)). The image also
contains software from other projects, each under its own licence. This page lists them and says where their source
code is.

## Source code for a release

Every release has a source archive next to the image, `duodeck-<version>-sources.tar`, split into
`.partNN` files when it is larger than 1.9 GB. `SHA256SUMS` in the release covers every part. Join the parts with
`cat duodeck-<version>-sources.tar.part* > duodeck-<version>-sources.tar`. `tools/release-sources.sh` makes the
archive, and its `SOURCES.md` says where each part came from. It contains:

- `duodeck/`: this repository at the release's commit;
- `linux/`: the kernel.org Linux tarball, plus the ROCKNIX patches, device tree and panel driver the kernel is built
  with;
- `u-boot/`: the U-Boot release and ROCKNIX's build files and patches for the bootloader on the card;
- `arch/`: the source packages (PKGBUILD, patches and upstream sources) of every Arch Linux ARM package in the image,
  with the Rust crates of the packages that download them while building, so each one builds offline;
- `fex-x86/`: the same for the x86_64 Arch Linux packages in the root that Steam's FEX tool uses;
- `debian/`: the Debian source of the C library that `duodeck-screenshot` is linked with, and of the busybox in the
  system update installer.

The programs DuoDeck builds itself (`packages/`) are built from the upstream releases or commits pinned in each
`PKGBUILD`, with the patches next to it.

## Components

| Component | Licence | Where it comes from |
| --- | --- | --- |
| Arch Linux ARM userspace | per package (`<image>.packages.txt` lists them) | [archlinuxarm.org](https://archlinuxarm.org) |
| Linux kernel | GPL-2.0 | [kernel.org](https://kernel.org), with patches, device tree and config from [ROCKNIX](https://github.com/ROCKNIX/distribution) (GPL-2.0) |
| U-Boot | GPL-2.0-or-later | ROCKNIX's `u-boot-Specific` build of U-Boot v2026.01 |
| Rockchip ARM Trusted Firmware and DDR init (`rk3568_bl31_v1.45.elf`, `rk3568_ddr_1056MHz_v1.23.bin`) | Rockchip's binary licence, which allows redistribution | [rockchip-linux/rkbin](https://github.com/rockchip-linux/rkbin), in ROCKNIX's bootloader |
| Wi-Fi and Bluetooth firmware | Realtek's firmware licence, which allows redistribution | Arch's `linux-firmware-realtek` |
| Wireless regulatory database | ISC | built into the kernel |
| x86_64 userspace for FEX | per package (`fex-mesa.packages.txt` in the image) | [Arch Linux Archive](https://archive.archlinux.org) snapshot |
| gamescope (patched) | BSD-2-Clause and others (its `PKGBUILD`) | [ValveSoftware/gamescope](https://github.com/ValveSoftware/gamescope) |
| InputPlumber (patched) | GPL-3.0-only | [ShadowBlip/InputPlumber](https://github.com/ShadowBlip/InputPlumber) |
| Mesa | MIT, BSD-3-Clause, SGI-B-2.0 | [mesa3d.org](https://www.mesa3d.org) |
| MangoHud | MIT | [flightlessmango/MangoHud](https://github.com/flightlessmango/MangoHud) |
| sdl2-compat (patched) | Zlib | [libsdl-org/sdl2-compat](https://github.com/libsdl-org/sdl2-compat) |
| WirePlumber (patched) | MIT | [pipewire/wireplumber](https://gitlab.freedesktop.org/pipewire/wireplumber) |
| FEX (patched, `duodeck-fex-emu`) | MIT; bundled libraries BSD-2-Clause, BSD-3-Clause, BSL-1.0, 0BSD (its `PKGBUILD`); DuoDeck's patches MIT | [FEX-Emu/FEX](https://github.com/FEX-Emu/FEX) |
| Proton 11.0-3 (patched, `duodeck-proton`) | BSD-3-Clause (Proton), LGPL-2.1-or-later (Wine, vkd3d-proton), MIT (FEX), zlib (DXVK-Sarek), more per component (the licence files in the package); DuoDeck's patches follow the file they change | [ValveSoftware/Proton](https://github.com/ValveSoftware/Proton) `proton-11.0-3` with its submodules, pinned in `packages/duodeck-proton/build.sh` |
| GTK 2 | LGPL-2.1-or-later | [gtk.org](https://www.gtk.org) |
| Azahar | GPL-2.0-or-later | [azahar-emu.org](https://azahar-emu.org) |
| DraStic by Exophase (closed-source freeware) | freeware | the copy [ROCKNIX](https://github.com/ROCKNIX/packages) packages, pinned in `packages/drastic` |
| DraStic's DS BIOS replacement (`drastic_bios_arm7.bin`, `drastic_bios_arm9.bin`) | BSD-2-Clause (`drastic_bios_readme.txt` next to them) | ships with DraStic |
| `duodeck-drastic.so` | GPL-3.0-or-later | `packages/drastic`; follows [SuperDrastic](https://github.com/JorreFog/SuperDrastic)'s `libdsflip` (MIT) |
| Arc natives for Mindustry | Apache-2.0 | [Anuken/Arc](https://github.com/Anuken/Arc) |
| DXVK-Sarek | zlib | [pythonlover02/DXVK-Sarek](https://github.com/pythonlover02/DXVK-Sarek), built by `tools/build-d3dtests.sh` |
| `duodeck-steam-ui-scale` | GPL-3.0 | adapted from [DroidDeck](https://github.com/Droid-Deck/DroidDeck) |
| Steam session, shims and tools | GPL-3.0 | [SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX); files taken from it keep their notices |
| `tools/vkcompbench.c` | GPL-3.0-or-later | from [SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) (`e7cc22d`, by XxJSONDeruloxX) |
| `duodeck-wifi-retry` | GPL-3.0 | adapted from MicroDeck's `mdeck-wifi-retry` ([SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) `bd07dc7`, by XxJSONDeruloxX) |
| Low-battery power-off, journal and core-dump limits | GPL-2.0-or-later | adapted from [Armada](https://github.com/armada-os/armada) |
| Mesa `0005` (Steam's frame limit for OpenGL) | MIT (Mesa) | SteamOS's DRI3 patch by Samuel Pitoiset, taken from [Armada](https://github.com/armada-os/armada)'s `packages/mesa/patches/0018` |
| `duodeck-vpower` | GPL-3.0-or-later | adapted from [Armada](https://github.com/armada-os/armada)'s `armada-steam-charging-eta` (by xXJSONDeruloXx) |
| `boot-hotkey` (hold Select at power-on for the desktop) | GPL-2.0-or-later | adapted from [Armada](https://github.com/armada-os/armada)'s `armada-boot-hotkeys` |
| PortMaster settings (`mod_DuoDeck.txt`, `libgl_DuoDeck.txt`) | MIT | follow [PortMaster](https://github.com/PortsMaster/PortMaster-GUI)'s knulli and ROCKNIX files |

## Not in the image

These are downloaded on the handheld, from their publishers, when you first use them:

- Valve's Steam client, from Steam's servers, on first start. Steam's fonts (Motiva Sans) are used by the bottom
  screen only from that download; DuoDeck ships Liberation Sans instead.
- Valve's Proton builds and Steam's FEX tool, by Steam.
- PortMaster, from its GitHub releases.
- Emulators installed with `duodeck-emulators`, from their projects' releases.
- Eden (GPL-3.0-or-later), when you install it: [eden-emu.dev](https://eden-emu.dev), release from
  [git.eden-emu.dev/eden-emu/eden](https://git.eden-emu.dev/eden-emu/eden), which is also where its source code is.
