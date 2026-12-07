#!/bin/bash
# Builds packages/<name> for Arch Linux ARM in Docker on an arm64 host: the recipe files (all but build.sh and
# README.md) go to makepkg in the duodeck-alarm-base container, and the packages land in out/packages/. The base rootfs
# is cached in cache/alarm.tar.gz. A recipe's build.sh sets what differs, as environment for this script:
#   MAKEPKG_FLAGS, MAKEPKG_ENV, OUTPUTS: see tools/build-package-in-container.sh
#   SOURCES_DIR: a folder whose files are added to the recipe's (sources too large to keep in packages/)
#   DUODECK_SYMBOLS=1: the recipe's symbols build (melonds)
set -euo pipefail
name=${1:?usage: tools/build-package.sh <name>}
root=$(cd "$(dirname "$0")/.." && pwd)
[ -f "$root/packages/$name/PKGBUILD" ] || { echo "no recipe packages/$name"; exit 1; }
. "$root/tools/alarm-base.sh"
ensure_alarm_base "$root"
mkdir -p "$root/out/packages"
docker run --rm --platform linux/arm64 -e MAKEPKG_FLAGS -e MAKEPKG_ENV -e OUTPUTS -e DUODECK_SYMBOLS \
  -v "$root/packages/$name:/recipe:ro" -v "$root/out/packages:/out" ${SOURCES_DIR:+-v "$SOURCES_DIR:/sources:ro"} \
  -v "$root/tools/alarm-pacman.sh:/alarm-pacman.sh:ro" \
  -v "$root/tools/build-package-in-container.sh:/build.sh:ro" duodeck-alarm-base bash /build.sh
