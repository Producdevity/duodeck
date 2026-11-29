#!/bin/bash
# Builds out/fex-rootfs/fex-mesa.sqfs, the x86 root that Steam's FEX tool expects at
# /usr/share/guestos/fex-mesa, from a pinned Arch Linux Archive snapshot, and the list of packages in it.
# Needs cache/alarm.tar.gz (tools/fetch.sh) and a Docker that can run amd64 binaries. Builds its Mesa
# (packages/fex-mesa/build.sh) first when out/fex-rootfs/fex-mesa-x86.tar is missing.
set -euo pipefail
cd "$(dirname "$0")/.."
. fex-rootfs/fex-rootfs.conf
tarball=cache/alarm.tar.gz
[ -f "$tarball" ] || { echo "run tools/fetch.sh first"; exit 1; }
base=duodeck-alarm:$(shasum -a 256 "$tarball" | cut -c1-12)
docker image inspect "$base" >/dev/null 2>&1 || docker import --platform linux/arm64 "$tarball" "$base"
epoch=$(TZ=UTC date -j -f '%Y/%m/%d %H:%M:%S' "$ARCH_SNAPSHOT 00:00:00" +%s 2>/dev/null ||
  date -u -d "${ARCH_SNAPSHOT//\//-}" +%s)
mkdir -p out/fex-rootfs cache/fex-pacman
[ -f out/fex-rootfs/fex-mesa-x86.tar ] || sh packages/fex-mesa/build.sh
docker run --rm --platform linux/arm64 -v "$PWD/fex-rootfs:/src:ro" -v "$PWD/out/fex-rootfs:/out" \
  -v "$PWD/out/fex-rootfs/fex-mesa-x86.tar:/mesa/fex-mesa-x86.tar:ro" \
  -v "$PWD/cache/fex-pacman:/cache" "$base" bash /src/build-in-container.sh "$ARCH_SNAPSHOT" "$epoch"
ls -l out/fex-rootfs
shasum -a 256 out/fex-rootfs/fex-mesa.sqfs
