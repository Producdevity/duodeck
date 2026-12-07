#!/bin/bash
# Runs in the duodeck-alarm-base container (tools/build-package.sh). Builds /recipe with makepkg as an unprivileged
# user and copies the packages named by $OUTPUTS to /out.
#   MAKEPKG_FLAGS  extra makepkg arguments
#   MAKEPKG_ENV    assignments put before makepkg (default MAKEFLAGS=-j<cores>)
#   OUTPUTS        globs of the packages to keep (default every package)
#   DUODECK_SYMBOLS  read by the recipes that have a symbols build
set -euo pipefail
. /alarm-pacman.sh
pacman -Rdd --noconfirm linux-aarch64 >/dev/null
pacman -Syu --noconfirm --needed base-devel git sudo
useradd -m builder
echo "builder ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/builder
install -d -o builder /home/builder/pkg
find /recipe $( [ -d /sources ] && echo /sources ) -maxdepth 1 -type f ! -name build.sh ! -name README.md \
  -exec install -o builder -m 644 {} /home/builder/pkg/ \;
makepkg_env=${MAKEPKG_ENV-MAKEFLAGS=-j$(nproc)}
su builder -c "cd ~/pkg && $makepkg_env makepkg --syncdeps --noconfirm ${MAKEPKG_FLAGS:-}"
cd /home/builder/pkg
cp ${OUTPUTS:-*.pkg.tar.*} /out/
