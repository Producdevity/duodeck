#!/bin/sh
# Builds melonDS for Arch Linux ARM in Docker on an arm64 host, like packages/azahar/build.sh.
# NOSTRIP=1 keeps the symbols (for profiling). Output: out/packages/.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mkdir -p "$root/out/packages"
docker image inspect duodeck-alarm-base >/dev/null 2>&1 || { echo "run packages/gamescope/build.sh once first"; exit 1; }
docker run --rm --platform linux/arm64 -e NOSTRIP="${NOSTRIP:-}" -v "$here:/recipe:ro" -v "$root/out/packages:/out" duodeck-alarm-base bash -ec '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1
  pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Rdd --noconfirm linux-aarch64 >/dev/null
  pacman -Syu --noconfirm --needed base-devel git sudo
  useradd -m builder
  echo "builder ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/builder
  install -d -o builder /home/builder/pkg
  install -o builder -m 644 /recipe/PKGBUILD $(ls /recipe/*.patch 2>/dev/null) /home/builder/pkg/
  [ -z "$NOSTRIP" ] || sed -i "s/^options=(/options=(!strip /; s/^pkgname=melonds/pkgname=melonds-symbols/" /home/builder/pkg/PKGBUILD
  su builder -c "cd ~/pkg && DUODECK_SYMBOLS=$NOSTRIP MAKEFLAGS=-j$(nproc) makepkg --syncdeps --noconfirm"
  cp /home/builder/pkg/*.pkg.tar.* /out/
'
