#!/bin/sh
# Builds the patched mesa and vulkan-panfrost packages for Arch Linux ARM in Docker on an arm64 host (output in out/packages/; the base rootfs is cached in cache/alarm.tar.gz).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mkdir -p "$root/cache" "$root/out/packages"

url=http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
key=68B3537F39A313B3E574D06777193F152BDBE6A6
for f in alarm.tar.gz alarm.tar.gz.sig; do
  [ -f "$root/cache/$f" ] || {
    curl -fL -o "$root/cache/$f.part" "$url${f#alarm.tar.gz}"
    mv "$root/cache/$f.part" "$root/cache/$f"
  }
done

if ! docker image inspect duodeck-alarm-base >/dev/null 2>&1; then
  docker run --rm -v "$root/cache:/cache:ro" debian:trixie sh -ec "
    apt-get update -qq && apt-get install -qq -y gnupg curl ca-certificates >/dev/null
    curl -fsS 'https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$key' | gpg -q --import
    gpg --status-fd 1 --verify /cache/alarm.tar.gz.sig /cache/alarm.tar.gz | grep -q 'VALIDSIG $key'"
  docker import --platform linux/arm64 "$root/cache/alarm.tar.gz" duodeck-alarm-base >/dev/null
fi

docker run --rm --platform linux/arm64 -v "$here:/recipe:ro" -v "$root/out/packages:/out" duodeck-alarm-base bash -ec '
  # pacman cannot set up its download sandbox or measure free space inside Docker.
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1
  pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Rdd --noconfirm linux-aarch64 >/dev/null
  pacman -Syu --noconfirm --needed base-devel git sudo
  useradd -m builder
  echo "builder ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/builder
  install -d -o builder /home/builder/pkg
  install -o builder -m 644 /recipe/PKGBUILD /recipe/*.patch /home/builder/pkg/
  su builder -c "cd ~/pkg && MAKEFLAGS=-j$(nproc) makepkg --syncdeps --noconfirm --skippgpcheck"
  cp /home/builder/pkg/mesa-1:*.pkg.tar.* /home/builder/pkg/vulkan-panfrost-1:*.pkg.tar.* /out/
'
