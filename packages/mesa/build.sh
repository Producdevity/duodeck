#!/bin/sh
# Builds the patched mesa and vulkan-panfrost packages for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). Output: out/packages/.
# The recipe makes every Mesa package; only these two are kept.
export MAKEPKG_FLAGS=--skippgpcheck
export OUTPUTS='mesa-1:*.pkg.tar.* vulkan-panfrost-1:*.pkg.tar.*'
exec "$(dirname "$0")/../../tools/build-package.sh" mesa
