#!/bin/bash
# Builds duodeck-armhf (docs/portmaster.md): Mesa cross-built for 32-bit ARM, and Arch Linux ARM's armv7h libraries unpacked
# into /usr/lib32, packed for the aarch64 system. Needs Docker on an arm64 host (the armhf libraries are only unpacked,
# never run). Output: out/packages/. Intermediate results are in cache/armhf/; delete cache/armhf/mesa or
# cache/armhf/sysroot to rebuild that part.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
c=$root/cache/armhf
mkdir -p "$c/downloads" "$c/mesa" "$c/sysroot" "$root/out/packages"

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

if [ ! -d "$c/mesa/mesa" ]; then
  docker image inspect duodeck-armhf-cross >/dev/null 2>&1 \
    || docker build --platform linux/arm64 -t duodeck-armhf-cross -f "$here/cross.Dockerfile" "$here"
  # Source trees stay in a Docker volume: the Mac's file system is not case-sensitive
  docker run --rm --platform linux/arm64 -v "$here:/recipe:ro" -v "$root/packages:/packages:ro" \
    -v "$c/downloads:/cache" -v duodeck-armhf-work:/work -v "$c/mesa:/out" duodeck-armhf-cross bash /recipe/mesa.sh
fi
if [ ! -d "$c/sysroot/stage" ]; then
  docker run --rm --platform linux/arm64 -v "$here:/recipe:ro" -v "$c/sysroot:/out" duodeck-alarm-base bash /recipe/sysroot.sh
fi

tree=$c/tree
rm -rf "$tree"
mkdir -p "$tree"
cp -a "$c/sysroot/stage/usr" "$tree/"
cp -a "$c/mesa/mesa/usr/lib32/." "$tree/usr/lib32/"
mkdir -p "$tree/usr/share/duodeck"
cp "$c/sysroot/armhf.packages.txt" "$tree/usr/share/duodeck/armhf.packages.txt"

# Every library finds what it needs in the tree (the files are ARM ELF files, which readelf reads anywhere)
docker run --rm --platform linux/arm64 -v "$tree:/t:ro" duodeck-alarm-base bash -ec '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1
  pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Syu --noconfirm --needed binutils >/dev/null
  cd /t/usr/lib32
  missing=$(find . -type f -name "*.so*" | while read -r f; do
    readelf -d "$f" | sed -n "s/.*(NEEDED).*\[\(.*\)\]/\1/p" | while read -r so; do
      [ -e "$so" ] || [ -e "$(dirname "$f")/$so" ] || [ -e "pulseaudio/$so" ] || echo "$f needs $so"
    done
  done)
  [ -z "$missing" ] || { echo "$missing"; exit 1; }'

docker run --rm --platform linux/arm64 -v "$here:/recipe:ro" -v "$tree:/tree:ro" -v "$root/out/packages:/out" duodeck-alarm-base bash -ec '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1
  pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Rdd --noconfirm linux-aarch64 >/dev/null
  pacman -Syu --noconfirm --needed base-devel
  useradd -m builder
  install -d -o builder /home/builder/pkg
  install -o builder -m 644 /recipe/PKGBUILD /home/builder/pkg/
  tar -C /tree --owner=0 --group=0 --numeric-owner -cf /home/builder/pkg/duodeck-armhf-tree.tar .
  chown builder /home/builder/pkg/duodeck-armhf-tree.tar
  su builder -c "cd ~/pkg && makepkg --nodeps --noconfirm"
  cp /home/builder/pkg/*.pkg.tar.* /out/'
ls -l "$root/out/packages"/duodeck-armhf-*
