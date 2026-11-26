#!/bin/bash
# Downloads and verifies what the image reuses: the Arch Linux ARM rootfs (cache/alarm.tar.gz) and the
# device's bootloader from a ROCKNIX release (cache/<device>/uboot.bin, sectors 64-32767 of that image).
#   tools/fetch.sh [device]
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_NAME=${1:-anbernic-rg-ds}
. "devices/$DEVICE_NAME/device.conf"
. rootfs/alarm.conf
mkdir -p "cache/$DEVICE_NAME"

fetch() { # url sha256 destination
  [ -f "$3" ] || { curl -fL --retry 3 -o "$3.part" "$1" && mv "$3.part" "$3"; }
  echo "$2  $3" | shasum -a 256 -c -
}

# Arch Linux ARM replaces "latest" in place; a hash mismatch means a newer tarball. Check its signature
# (key 68B3537F39A313B3E574D06777193F152BDBE6A6) before updating rootfs/alarm.conf.
fetch "$ALARM_URL" "$ALARM_SHA256" cache/alarm.tar.gz

image=cache/$DEVICE_NAME/rocknix.img.gz
fetch "$UBOOT_IMAGE_URL" "$UBOOT_IMAGE_SHA256" "$image"
# head closes the pipe early, which gzip reports as a failure
{ gzip -dc "$image" 2>/dev/null || true; } | head -c $((32768 * 512)) | tail -c +$((64 * 512 + 1)) > "cache/$DEVICE_NAME/uboot.bin"
[ "$(head -c 4 "cache/$DEVICE_NAME/uboot.bin")" = RKNS ] || { echo "no Rockchip loader at sector 64"; exit 1; }
