#!/bin/sh
# Builds duodeck-fex-emu for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). Output: out/packages/.
# 8 jobs keep the LTO build inside an 8 GB Docker VM
export MAKEPKG_ENV=CMAKE_BUILD_PARALLEL_LEVEL=8
exec "$(dirname "$0")/../../tools/build-package.sh" duodeck-fex-emu
