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
# Arch's x86 Mesa falls back to llvmpipe or softpipe when Panfrost does not load. DuoDeck's build
# (packages/fex-mesa) has Panfrost only; Arch's Mesa goes, and with it the LLVM that nothing else needs.
pac() { pacman --config /tmp/pacman.conf --gpgdir "$keys" --root "$root" --dbpath "$root/var/lib/pacman" \
  --logfile /dev/null --noconfirm "$@"; }
mesa_version=$(pac -Q mesa | cut -d' ' -f2)
pac -Rdd --noscriptlet mesa lib32-mesa >/dev/null
while orphans=$(pac -Qtdq); [ -n "$orphans" ]; do
  # shellcheck disable=SC2086
  pac -Rns --noscriptlet $orphans >/dev/null
done
tar -xf /mesa/fex-mesa-x86.tar -C "$root"
chroot "$root" /usr/bin/ldconfig

{
  echo "# Arch Linux Archive snapshot $snapshot (x86_64 and multilib)"
  echo "# package version source-package licenses"
  for desc in "$root"/var/lib/pacman/local/*/desc; do
    awk '/^%/ { key = $0; next } NF { v[key] = v[key] (v[key] ? "," : "") $0 }
         END { gsub(/ /, "_", v["%LICENSE%"]); print v["%NAME%"], v["%VERSION%"], v["%BASE%"], v["%LICENSE%"] }' "$desc"
  done | LC_ALL=C sort
  # in place of mesa and lib32-mesa: OpenGL, EGL and GBM with Panfrost only, built by packages/fex-mesa/build.sh from
  # the Mesa release that Arch's mesa packages, so release-sources.sh collects that source package
  echo "duodeck-fex-mesa $mesa_version mesa MIT_AND_BSD-3-Clause_AND_SGI-B-2.0"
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
