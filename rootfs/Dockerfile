# Arch Linux ARM userspace. BASE is the official rootfs tarball, imported by tools/build-rootfs.sh.
ARG BASE=scratch
FROM debian:trixie-slim AS tools
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev linux-libc-dev clang lld
COPY src/ /src/
RUN gcc -O2 -Wall -Wextra -Werror -static -s -o /duodeck-screenshot /src/duodeck-screenshot.c \
 && dpkg-query -W -f '${Package}\t${Version}\t${source:Package}\t${source:Version}\n' \
      libc6-dev $(dpkg-query -W -f '${Package}\n' 'libgcc-*-dev') linux-libc-dev >/duodeck-screenshot.debian.tsv
RUN gcc -O2 -Wall -Wextra -Werror -shared -fPIC -s -o /duodeck-sdl-second-display.so /src/duodeck-sdl-second-display.c
RUN gcc -O2 -Wall -Wextra -Werror -shared -fPIC -s -o /steam-devtools-pipe.so /src/steam-devtools-pipe.c
RUN gcc -O2 -Wall -Wextra -Werror -shared -fPIC -s -o /fex-gl-host.so /src/fex-gl-host.c
# One build per x86 architecture, found through ${PLATFORM} in LD_PRELOAD (rootfs/src/fex-evdev32.c)
RUN for arch in i386:i686 x86_64:x86_64; do \
      mkdir -p /fex-preload/${arch#*:} \
      && clang --target=${arch%%:*}-linux-gnu -O2 -Wall -Wextra -Werror -ffreestanding -fno-stack-protector -fPIC \
           -nostdlib -shared -fuse-ld=lld -s -o /fex-preload/${arch#*:}/libduodeck-evdev32.so /src/fex-evdev32.c \
      || exit 1; done \
 && for p in i386 i486 i586; do ln -s i686 /fex-preload/$p; done \
 && for p in haswell xeon_phi; do ln -s x86_64 /fex-preload/$p; done

FROM ${BASE}
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]
# The tarball's kernel, initramfs tooling and full firmware set are replaced by ours. pacman's own sandbox
# does not work inside a container build.
RUN pacman-key --init && pacman-key --populate archlinuxarm \
 && pacman -Rdd --noconfirm $(pacman -Qq | grep -E '^(linux-aarch64|linux-firmware.*|mkinitcpio.*)$') \
 && pacman -Syu --noconfirm --needed --disable-sandbox \
      openssh iwd zram-generator linux-firmware-realtek mesa vulkan-panfrost \
      inputplumber polkit python networkmanager \
      pipewire pipewire-pulse pipewire-alsa wireplumber rtkit alsa-utils upower bluez bluez-utils \
      nss nspr libdrm libglvnd gtk3 libxss libxtst libxrandr libxcomposite libxdamage libxkbcommon libxkbcommon-x11 \
      alsa-lib libpulse libcups at-spi2-core libusb sdl2-compat sdl3 fontconfig freetype2 ttf-dejavu ttf-liberation \
      libxcursor libxi libxinerama libxshmfence libxxf86vm curl dbus openal libva libibus libpipewire libxcb libnm \
      libsecret gdk-pixbuf2 pango cairo libpng libjpeg-turbo libvdpau libsm libice unzip zstd bubblewrap \
      xorg-xwayland xorg-xprop lsof which love \
      sdl2_ttf sdl2_image sdl2_mixer squashfuse python-pillow jre25-openjdk-headless glew \
      retroarch libretro-core-info libretro-nestopia libretro-snes9x libretro-gambatte libretro-mgba ppsspp librsvg \
      labwc waybar squeekboard foot fuzzel pcmanfm-qt wlr-randr grim \
 && pacman -Scc --noconfirm --disable-sandbox && rm -rf /boot/* /var/cache/pacman/pkg/*
# Our own builds: gamescope patched for PanVK on this GPU, gtk2, which Steam needs, MangoHud for Steam's
# performance overlay, Mesa and PanVK with DuoDeck's fixes and without software rasterisers (packages/mesa), Mesa without
# LLVM for PortMaster ports (docs/portmaster.md), InputPlumber with the bottom screen's trackpads
# (packages/inputplumber), arm64 libraries for Java games run by duodeck-java (Mindustry), Azahar (3DS), DraStic (DS)
# with its two-screen hook, melonDS (DS) with DuoDeck's patches, the PlayStation and Sega libretro cores from
# upstream, which Arch Linux ARM ships years or months behind or not at all, sdl2-compat with a render scale fix
# (packages/sdl2-compat), WirePlumber with a fix for games that start without sound (packages/wireplumber), FEX for
# Steam's FEX tool (packages/duodeck-fex-emu), and DuoDeck's Proton, a per-game tool choice for Windows games
# (packages/duodeck-proton).
# A repository update must not replace any of these builds.
COPY --from=packages / /tmp/packages/
RUN pacman -U --noconfirm --needed --disable-sandbox /tmp/packages/*.pkg.tar.* \
 && sed -i '/^\[options\]/a IgnorePkg = gamescope gtk2 mangohud mesa vulkan-panfrost duodeck-mesa-nollvm inputplumber duodeck-java-natives azahar melonds drastic libretro-pcsx-rearmed libretro-swanstation libretro-genesis-plus-gx sdl2-compat wireplumber libwireplumber duodeck-fex-emu duodeck-proton' /etc/pacman.conf \
 && pacman -Scc --noconfirm --disable-sandbox && rm -rf /tmp/packages /var/cache/pacman/pkg/*
# The tarball ships accounts with well-known passwords. Login is by SSH key only.
RUN userdel -r alarm && usermod -p '!' root
RUN useradd -m -G video,input,render,audio steam && usermod -p '!' steam
# PortMaster and its ports (docs/portmaster.md): ports look for PortMaster in /roms/ports, and PortMaster picks its
# DuoDeck files by OS_NAME. /etc/os-release is a link no package owns, so the file replacing it stays.
RUN install -d -o steam -g steam /roms /roms/ports \
 && { cat /usr/lib/os-release; echo 'OS_NAME="DuoDeck"'; } >/etc/os-release.new && mv -f /etc/os-release.new /etc/os-release
RUN sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen \
 && echo LANG=en_US.UTF-8 > /etc/locale.conf && ln -sf /usr/share/zoneinfo/UTC /etc/localtime
COPY overlay/ /
# A package upgrade must not put back a package file the overlay replaces. Backup files (most of /etc) already keep
# local changes, so only the others get a NoUpgrade line.
RUN --mount=type=bind,source=overlay,target=/tmp/overlay \
    cd /tmp/overlay && find . -type f -printf '/%P\n' | { xargs pacman -Qo 2>/dev/null || true; } \
    | sed -n 's|^\(/.*\) is owned by \([^ ]*\) .*|\2 \1|p' | while read -r pkg f; do \
        pacman -Qii "$pkg" | sed -n '/^Backup Files/,/^$/p' \
          | awk -v f="$f" '{ for (i = 1; i <= NF; i++) if ($i == f) found = 1 } END { exit !found }' \
          || sed -i "/^\[options\]/a NoUpgrade = ${f#/}" /etc/pacman.conf; \
      done
# DuoDeck's ScreenScraper developer ID: a build secret, never in the repository (tools/build-rootfs.sh)
RUN --mount=type=secret,id=screenscraper,required=false \
    if [ -s /run/secrets/screenscraper ]; then \
      install -Dm644 /run/secrets/screenscraper /usr/share/duodeck/artwork/screenscraper-developer; fi
# x86 userspace for Steam's FEX tool, and the list of the Arch packages (with versions and licences) inside it
COPY --from=fexroot fex-mesa.sqfs fex-mesa.packages.txt /usr/share/duodeck/
COPY --from=tools /duodeck-screenshot /usr/local/bin/
# The Debian packages duodeck-screenshot is statically linked from, for the release's source archive
COPY --from=tools /duodeck-screenshot.debian.tsv /usr/share/duodeck/
COPY --from=tools /duodeck-sdl-second-display.so /usr/lib/duodeck/
COPY --from=tools /steam-devtools-pipe.so /usr/lib/duodeck/
# FEX's OpenGL pass-through for x86 Linux games, used by /usr/lib/duodeck/fex-binfmt (docs/games.md)
COPY --from=tools /fex-gl-host.so /usr/lib/duodeck/fex/HostThunks/libGL-host.so
COPY --from=tools /fex-gl-host.so /usr/lib/duodeck/fex/HostThunks_32/libGL-host.so
# Input events for 32-bit x86 programs under FEX (rootfs/src/fex-evdev32.c), preloaded by duodeck-steam and fex-binfmt
COPY --from=tools /fex-preload/ /usr/lib/duodeck/fex/preload/
# DXVK-Sarek 1.14.1 (zlib licence), built by tools/build-d3dtests.sh; Direct3D 10 and 11 games run on it (docs/games.md)
COPY --from=sarek / /usr/share/duodeck/dxvk-sarek/
RUN systemctl enable sshd iwd NetworkManager systemd-networkd systemd-resolved systemd-timesyncd bluetooth.service steam-session \
      duodeck-wifi.service duodeck-bootlog.timer inputplumber.service inputplumber-suspend.service 'usr-share-guestos-fex\x2dmesa.mount' \
      duodeck-components-tools.service duodeck-components-update.timer duodeck-emulators-update.timer \
      duodeck-ssh-keys.service duodeck-pacman-init.service duodeck-gpu-clock.path duodeck-power.service duodeck-power.path duodeck-vpower.service duodeck-zram-recompress.service duodeck-wifi-retry.timer \
      duodeck-update.path duodeck-update-check.timer duodeck-update-boot.service \
 && systemctl disable systemd-networkd-wait-online.service NetworkManager-wait-online.service \
 && systemctl mask systemd-firstboot.service hibernate.target hybrid-sleep.target suspend-then-hibernate.target \
 && rm -rf /etc/ssh/ssh_host_* /etc/pacman.d/gnupg
