#!/bin/bash
# Runs inside the arm64 builder container (tools/build-fex-rootfs.sh). x86 code only runs for ldconfig.
set -euo pipefail
snapshot=$1 epoch=$2
pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1
# Arch's packager keys come from the archlinux-keyring package, itself verified with Arch Linux ARM's key.
pacman -Sy --noconfirm --needed --disable-sandbox archlinux-keyring squashfs-tools >/dev/null
keys=/tmp/arch-gnupg
pacman-key --gpgdir "$keys" --init >/dev/null 2>&1
pacman-key --gpgdir "$keys" --populate archlinux >/dev/null 2>&1

root=/tmp/root
mkdir -p "$root/var/lib/pacman"
sed "s|@SNAPSHOT@|$snapshot|" /src/pacman.conf >/tmp/pacman.conf
read -r -a packages <<<"$(sed 's/#.*//' /src/packages.txt | tr '\n' ' ')"
pacman --config /tmp/pacman.conf --gpgdir "$keys" --root "$root" --dbpath "$root/var/lib/pacman" \
  --cachedir /cache --logfile /dev/null --noscriptlet --noconfirm -Sy "${packages[@]}"
chroot "$root" /usr/bin/ldconfig

{
  echo "# Arch Linux Archive snapshot $snapshot (x86_64 and multilib)"
  echo "# package version source-package licenses"
  for desc in "$root"/var/lib/pacman/local/*/desc; do
    awk '/^%/ { key = $0; next } NF { v[key] = v[key] (v[key] ? "," : "") $0 }
         END { gsub(/ /, "_", v["%LICENSE%"]); print v["%NAME%"], v["%VERSION%"], v["%BASE%"], v["%LICENSE%"] }' "$desc"
  done | LC_ALL=C sort
} >/out/fex-mesa.packages.txt

du -sm "$root" | awk '{ print "installed: " $1 " MB" }'
# the package database and its sync copies are only needed while building
rm -rf "$root/var/lib/pacman" "$root/var/cache/pacman"
# both embed build times, which would make every build differ; nothing here runs Java
rm -f "$root/var/cache/ldconfig/aux-cache" "$root/etc/ca-certificates/extracted/java-cacerts.jks"
# FEX resolves any path that exists in this root before the host's. With an empty /proc here, x86 bubblewrap fails
# with "open /proc/PID/ns failed" and no Steam Linux Runtime container starts.
for dir in proc sys dev tmp run home root mnt; do rm -rf "${root:?}/$dir"; done
find "$root" -newermt "@$epoch" -exec touch -h -d "@$epoch" {} +
rm -f /out/fex-mesa.sqfs
mksquashfs "$root" /out/fex-mesa.sqfs -comp zstd -Xcompression-level 19 -b 128K -noappend -no-xattrs \
  -mkfs-time "$epoch" -no-progress -quiet
