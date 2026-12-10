#!/bin/bash
# Builds the Arch Linux ARM userspace into out/rootfs.tar. Needs cache/alarm.tar.gz (tools/fetch.sh).
# Packages come from the live Arch Linux ARM mirrors, so two builds can differ.
set -euo pipefail
cd "$(dirname "$0")/.."
tarball=cache/alarm.tar.gz
[ -f "$tarball" ] || { echo "run tools/fetch.sh first"; exit 1; }
base=duodeck-alarm:$(shasum -a 256 "$tarball" | cut -c1-12)
docker image inspect "$base" >/dev/null 2>&1 || docker import --platform linux/arm64 "$tarball" "$base"
packages=$(mktemp -d)
for name in gamescope gtk2 mangohud mesa duodeck-mesa-nollvm inputplumber duodeck-java-natives azahar melonds drastic duodeck-armhf \
    libretro-pcsx-rearmed libretro-swanstation libretro-genesis-plus-gx sdl2-compat wireplumber duodeck-fex-emu duodeck-proton; do
  epoch=$(sed -n 's/^epoch=//p' "packages/$name/PKGBUILD")
  version=${epoch:+$epoch:}$(sed -n 's/^pkgver=//p' "packages/$name/PKGBUILD")-$(sed -n 's/^pkgrel=//p' "packages/$name/PKGBUILD")
  file=out/packages/$name-$version-aarch64.pkg.tar.xz
  [ -f "$file" ] || { echo "run packages/$name/build.sh first ($file is missing)"; exit 1; }
  cp "$file" "$packages/"
  # these recipes also build a second package: PanVK and WirePlumber's library
  case $name in mesa) second=vulkan-panfrost ;; wireplumber) second=libwireplumber ;; *) second= ;; esac
  if [ -n "$second" ]; then
    file=out/packages/$second-$version-aarch64.pkg.tar.xz
    [ -f "$file" ] || { echo "run packages/$name/build.sh first ($file is missing)"; exit 1; }
    cp "$file" "$packages/"
  fi
done
[ -f out/fex-rootfs/fex-mesa.sqfs ] || { echo "run tools/build-fex-rootfs.sh first"; exit 1; }
for arch in x64 x32 arm64ec; do
  [ -f out/d3dtest/sarek/$arch/dxgi.dll ] || { echo "run tools/build-d3dtests.sh first (out/d3dtest/sarek/$arch is missing)"; exit 1; }
done
# ScreenScraperDevId=... and ScreenScraperDevPass=... lines; without the file ScreenScraper is off in the image
screenscraper=${DUODECK_SCREENSCRAPER_DEVELOPER:-$HOME/.config/duodeck-build/screenscraper-developer}
secret=()
if [ -s "$screenscraper" ]; then
  secret=(--secret "id=screenscraper,src=$screenscraper")
else
  echo "warning: $screenscraper is missing; ScreenScraper will be off in this image"
fi
docker build --platform linux/arm64 --build-arg BASE="$base" --build-context packages="$packages" ${secret[@]+"${secret[@]}"} \
  --build-context fexroot=out/fex-rootfs --build-context sarek=out/d3dtest/sarek -t duodeck-rootfs rootfs
rm -rf "$packages"
id=$(docker create --platform linux/arm64 duodeck-rootfs /bin/true)
trap 'docker rm -f "$id" >/dev/null' EXIT
mkdir -p out
docker export "$id" -o out/rootfs.tar
ls -l out/rootfs.tar
