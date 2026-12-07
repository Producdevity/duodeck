#!/bin/sh
# Builds Mesa without LLVM (duodeck-mesa-nollvm, docs/portmaster.md) for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). Output: out/packages/.
exec "$(dirname "$0")/../../tools/build-package.sh" duodeck-mesa-nollvm
