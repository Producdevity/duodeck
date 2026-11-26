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
bytes=$(stat -f %z "$img")
[ "$(sudo head -c "$bytes" "/dev/r$disk" | shasum -a 256)" = "$(shasum -a 256 < "$img")" ] || die "read-back differs"

diskutil mountDisk "$disk" >/dev/null || true
boot=/Volumes/DUODECK
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -d "$boot" ] && break; sleep 1; done
[ -d "$boot" ] || die "image written, but $boot did not mount"
if [ -n "${WIFI_FILE:-}" ]; then
  cp "$WIFI_FILE" "$boot/wifi.txt"
elif [ -n "$ssid" ]; then
  printf 'ssid=%s\npsk=%s\n' "$ssid" "$psk" > "$boot/wifi.txt"
else
  echo "no Wi-Fi set: create $boot/wifi.txt from wifi.txt.example before moving the card"
fi
diskutil eject "$disk"
echo "done: move the card to the device"
