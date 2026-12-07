#!/bin/sh
# Builds the patched sdl2-compat for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). Output: out/packages/.
exec "$(dirname "$0")/../../tools/build-package.sh" sdl2-compat
