#!/bin/sh
# Builds libretro-genesis-plus-gx for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). Output: out/packages/.
exec "$(dirname "$0")/../../tools/build-package.sh" libretro-genesis-plus-gx
