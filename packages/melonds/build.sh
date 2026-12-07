#!/bin/sh
# Builds melonDS for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). DUODECK_SYMBOLS=1 keeps the symbols (for profiling). Output: out/packages/.
exec "$(dirname "$0")/../../tools/build-package.sh" melonds
