#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Tests duodeck-emulators, duodeck-emu and duodeck-ports-sync in an Arch Linux ARM container on an arm64 host:
# the image install of the pinned melonDS, installing, switching, rolling back and removing a downloaded build, and
# Steam's files after a library sync from a fixture Steam account and generated game files. Needs network access
# (GitHub). ART_OUT=DIR also keeps the generated artwork there.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
docker image inspect duodeck-alarm-base >/dev/null 2>&1 || { echo "run packages/gamescope/build.sh once first"; exit 1; }
docker image inspect duodeck-emulators-test >/dev/null 2>&1 || docker build --platform linux/arm64 -t duodeck-emulators-test - <<'EOF'
FROM duodeck-alarm-base
RUN sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf && \
    pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1 && \
    pacman -Rdd --noconfirm linux-aarch64 >/dev/null && \
    pacman -Syu --noconfirm --needed python python-pillow librsvg ttf-liberation \
      libglvnd mesa alsa-lib libdrm wayland libice libsm && pacman -Scc --noconfirm
EOF
out=${ART_OUT:-}
[ -n "$out" ] && mkdir -p "$out"
docker run --rm --platform linux/arm64 -v "$root/rootfs/overlay:/overlay:ro" -v "$here/emulators-test.py:/test.py:ro" \
  ${out:+-v "$out:/art"} duodeck-emulators-test python3 -I /test.py
