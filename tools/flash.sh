#!/bin/bash
# Writes a DuoDeck image to an SD card on a Mac and sets up Wi-Fi on it.
#   tools/flash.sh <disk> <size-in-bytes> [device]      e.g. tools/flash.sh disk5 61891149824
# The size is the one `diskutil info <disk>` reports; it guards against writing the wrong disk. The card must
# be in a Secure Digital reader and carry a volume labelled RGDS or DUODECK.
# WIFI_FILE (a file with ssid= and psk= lines) is copied to the card; without it the script asks.
set -euo pipefail
cd "$(dirname "$0")/.."
[ $# -ge 2 ] || { sed -n '2,6p' "$0"; exit 1; }
disk=${1#/dev/}
size=$2
DEVICE_NAME=${3:-anbernic-rg-ds}
img=out/$DEVICE_NAME/duodeck-$DEVICE_NAME.img
die() { echo "refusing: $*" >&2; exit 1; }

[ -f "$img" ] || die "no $img"
[[ $disk =~ ^disk[0-9]+$ ]] || die "$disk is not a whole disk"
check_card() {
  local info
  info=$(diskutil info -plist "$disk") || die "no $disk"
  field() { plutil -extract "$1" raw -o - - <<<"$info"; }
  [ "$(field BusProtocol)" = "Secure Digital" ] || die "$disk protocol is $(field BusProtocol), not Secure Digital"
  [ "$(field TotalSize)" = "$size" ] || die "$disk is $(field TotalSize) bytes, not $size"
}
check_card
diskutil list "$disk"
diskutil list "$disk" | grep -qwE 'RGDS|DUODECK' || die "no volume labelled RGDS or DUODECK on $disk"

ssid= psk=
if [ -z "${WIFI_FILE:-}" ] && [ -t 0 ]; then
  read -rp "Wi-Fi network name (empty to skip): " ssid
  [ -z "$ssid" ] || { read -rsp "Wi-Fi password: " psk; echo; }
fi
read -rp "Erase everything on $disk? Type the disk name to continue: " answer
[ "$answer" = "$disk" ] || die "not confirmed"

sudo -v
check_card
diskutil unmountDisk "$disk"
echo "writing $img"
sudo dd if="$img" of="/dev/r$disk" bs=4m status=progress
sync
echo "verifying"
# macOS mounts the FAT partition (16-272 MiB) as soon as dd closes the disk, which changes it. Everything around
# it is compared byte for byte; its files are compared by checksum once mounted.
image_mb=$(($(stat -f %z "$img") / 1048576))
same() { # first-MiB count
  [ "$(sudo dd if="/dev/r$disk" bs=1m skip="$1" count="$2" 2>/dev/null | shasum -a 256)" = \
    "$(dd if="$img" bs=1m skip="$1" count="$2" 2>/dev/null | shasum -a 256)" ]
}
failed=
same 0 16 || failed="bootloader area differs"
same 272 $((image_mb - 272)) || failed="root partition differs"

diskutil mountDisk "$disk" >/dev/null || true
boot=
for _ in 1 2 3 4 5 6 7 8 9 10; do
  boot=$(diskutil info -plist "${disk}s1" | plutil -extract MountPoint raw -o - - 2>/dev/null) || boot=
  [ -z "$boot" ] || break
  sleep 1
done
[ -n "$boot" ] || die "image written, but the boot partition did not mount${failed:+; $failed}"
sums=$PWD/out/$DEVICE_NAME/duodeck-$DEVICE_NAME.boot.sha256
(cd "$boot" && shasum -a 256 -c "$sums") || failed="boot files differ"
if [ -n "${WIFI_FILE:-}" ]; then
  cp "$WIFI_FILE" "$boot/wifi.txt"
elif [ -n "$ssid" ]; then
  printf 'ssid=%s\npsk=%s\n' "$ssid" "$psk" > "$boot/wifi.txt"
else
  echo "no Wi-Fi set: create $boot/wifi.txt from wifi.txt.example before moving the card"
fi
diskutil eject "$disk"
[ -z "$failed" ] || die "verification failed: $failed"
echo "done: move the card to the device"
