#!/bin/bash
# Builds gsxfb for the RG DS (Arch Linux ARM, aarch64) in the duodeck-alarm-base image: out/vk-gsxfb/gsxfb
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mkdir -p "$root/out/vk-gsxfb"
docker run --rm --platform linux/arm64 -v "$here:/s:ro" -v "$root/out/vk-gsxfb:/out" duodeck-alarm-base bash -euo pipefail -c '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Sy --noconfirm --needed gcc glslang vulkan-headers vulkan-icd-loader >/dev/null
  mkdir /w && cd /w
  for s in gs.vert gs.geom gs.frag xfb.vert gsxfb.vert gsxfb.geom streams.geom; do
    glslangValidator -V --target-env vulkan1.1 --vn "$(echo $s | tr . _)" -o "$s.h" "/s/shaders/$s" >/dev/null
  done
  cat *.h | sed -E "s/^const uint32_t ([a-z]+)_(vert|geom|frag)\[\]/static const uint32_t \1_\2[]/" > shaders.h
  sed -i -e "s/gs_vert\b/gs_vs/; s/gs_geom\b/gs_gs/; s/gs_frag\b/gs_fs/; s/xfb_vert\b/xfb_vs/; s/gsxfb_vert\b/gsxfb_vs/; s/gsxfb_geom\b/gsxfb_gs/; s/streams_geom\b/streams_gs/" shaders.h
  gcc -O2 -Wall -Wno-missing-braces -o /out/gsxfb -I. /s/gsxfb.c -lvulkan
  chown '"$(id -u):$(id -g)"' /out/gsxfb
'
file "$root/out/vk-gsxfb/gsxfb"
