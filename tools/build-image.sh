#!/bin/bash
# Assembles out/<device>/duodeck-<device>.img from the bootloader, our kernel and out/rootfs.tar.
#   tools/build-image.sh [device]
# SSH_KEY (default ~/.ssh/id_ed25519.pub) is the public key allowed to log in as root; SSH_KEY= (empty) builds an
# image without one, where sshd stays off until a key is added (docs/install.md, SSH).
# DUODECK_VERSION (default dev) is written to /etc/duodeck-release.
# Layout: GPT, bootloader at sector 64, p1 FAT32 "DUODECK" at 16 MiB, p2 ext4 root sized to its contents. On first boot
# systemd-repart grows root to at most ROOT_GIB and adds p3, an ext4 /home, so that an update can replace the root partition
# without touching Steam, games and saves.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_NAME=${1:-anbernic-rg-ds}
. "devices/$DEVICE_NAME/device.conf"

if [ ! -f /.dockerenv ]; then
  key=${SSH_KEY-$HOME/.ssh/id_ed25519.pub} pubkey=
  if [ -n "$key" ]; then
    grep -qE '^(ssh|ecdsa)-' "$key" || { echo "$key is not a public key"; exit 1; }
    pubkey=$(cat "$key")
  fi
  for f in out/rootfs.tar "out/$DEVICE_NAME/kernel/modules.tar" "cache/$DEVICE_NAME/uboot.bin"; do
    [ -f "$f" ] || { echo "missing $f"; exit 1; }
  done
  docker build -q --platform linux/arm64 -t duodeck-image-builder -f kernel/Dockerfile.image kernel >/dev/null
  exec docker run --rm --platform linux/arm64 -e SSH_PUBKEY="$pubkey" -e DUODECK_VERSION="${DUODECK_VERSION:-dev}" \
    -v "$PWD:/src" -w /src duodeck-image-builder tools/build-image.sh "$DEVICE_NAME"
fi

BOOT_UUID=d0d0dec0-0001-4b00-8000-000000000001
ROOT_UUID=d0d0dec0-0002-4b00-8000-000000000002
ROOT_TYPE=b921b045-1df0-41c3-af44-4c6f280d3fae
ROOT_GIB=12
kernel=out/$DEVICE_NAME/kernel
work=/tmp/img
mkdir -p $work/root $work/boot/extlinux $work/boot/device_trees $work/boot/known-good $work/boot/update

echo "== root filesystem"
tar -C $work/root -xpf out/rootfs.tar --numeric-owner
rm -f $work/root/.dockerenv
mkdir -p $work/root/usr/lib/modules
tar -C $work/root/usr/lib/modules -xf "$kernel/modules.tar"
if [ -d "devices/$DEVICE_NAME/overlay" ]; then
  cp -r --no-preserve=ownership "devices/$DEVICE_NAME/overlay/." $work/root/
fi
# docker manages these three files, so the export has them empty
echo duodeck > $work/root/etc/hostname
printf '127.0.0.1 localhost\n::1 localhost\n127.0.1.1 duodeck\n' > $work/root/etc/hosts
ln -sf ../run/systemd/resolve/stub-resolv.conf $work/root/etc/resolv.conf
: > $work/root/etc/machine-id
cat > $work/root/etc/fstab <<FSTAB
PARTUUID=$ROOT_UUID / ext4 rw,noatime,x-systemd.growfs 0 1
PARTUUID=$BOOT_UUID /boot vfat rw,noatime,umask=0077,nofail 0 2
PARTLABEL=duodeck-home /home ext4 rw,noatime,nofail,x-systemd.device-timeout=60s,x-systemd.growfs 0 2
FSTAB
# Written here rather than in the overlay: on a card from an older image the root partition already fills the card.
mkdir -p $work/root/etc/repart.d
printf '[Partition]\nType=root-arm64\nSizeMaxBytes=%sG\n' $ROOT_GIB > $work/root/etc/repart.d/50-root.conf
printf '[Partition]\nType=home\nLabel=duodeck-home\nFormat=ext4\nSizeMinBytes=1G\n' > $work/root/etc/repart.d/60-home.conf
echo 'd /home/steam 0700 steam steam -' > $work/root/usr/lib/tmpfiles.d/duodeck-home.conf
echo "$DUODECK_VERSION" > $work/root/etc/duodeck-release
install -d $work/root/etc/duodeck
printf 'DEVICE=%s\nSOC=%s\n' "$DEVICE" "$SOC" > $work/root/etc/duodeck/device
install -d -m 700 $work/root/root/.ssh
if [ -n "$SSH_PUBKEY" ]; then
  printf '%s\n' "$SSH_PUBKEY" > $work/root/root/.ssh/authorized_keys
  chmod 600 $work/root/root/.ssh/authorized_keys
fi
tools/update-parts.sh pristine $work/root
# The update installer's busybox, for the release's source archive
dpkg-query -W -f '${Package}\t${Version}\t${source:Package}\t${source:Version}\n' busybox-static |
  tee $work/root/usr/share/duodeck/update/busybox.debian.tsv > "out/$DEVICE_NAME/busybox.debian.tsv"

echo "== boot partition"
cp "$kernel/Image" $work/boot/KERNEL
cp "$kernel/$(basename "$DTB")" $work/boot/device_trees/
# U-Boot moves on to the next entry only when an entry's files fail to load, not when its kernel crashes.
# /known-good is a separate copy: a new kernel must never overwrite it or its modules.
cp "$kernel/Image" $work/boot/known-good/KERNEL
cp "$kernel/$(basename "$DTB")" $work/boot/known-good/
args="root=PARTUUID=$ROOT_UUID rootwait rw console=$CONSOLE console=tty0 panic=10 oops=panic"
cat > $work/boot/extlinux/extlinux.conf <<CONF
DEFAULT DuoDeck
LABEL DuoDeck
  LINUX /KERNEL
  FDT /device_trees/$(basename "$DTB")
  APPEND $args
LABEL known-good
  LINUX /known-good/KERNEL
  FDT /known-good/$(basename "$DTB")
  APPEND $args
CONF
tools/update-parts.sh initrd $work/root $work/boot/update/initrd
printf '# Copy to wifi.txt and fill in; it is imported and deleted on the next start.\nssid=\npsk=\n' \
  > $work/boot/wifi.txt.example
# keep macOS from adding its index and event logs when it mounts the card
mkdir $work/boot/.fseventsd
touch $work/boot/.fseventsd/no_log $work/boot/.metadata_never_index
(cd $work/boot && find . -type f | sort | xargs sha256sum) > "out/$DEVICE_NAME/duodeck-$DEVICE_NAME.boot.sha256"
boot_mb=256
truncate -s ${boot_mb}M $work/boot.img
mkfs.vfat -F 32 -n DUODECK $work/boot.img >/dev/null
shopt -s dotglob
mcopy -s -i $work/boot.img $work/boot/* ::/

echo "== root partition"
used_mb=$(du -sm $work/root | cut -f1)
root_mb=$((used_mb * 115 / 100 + 512))
[ "$root_mb" -le $((ROOT_GIB * 1024)) ] || { echo "root needs $root_mb MiB, more than ROOT_GIB"; exit 1; }
mke2fs -q -t ext4 -L duodeck-root -m 1 -d $work/root $work/root.img ${root_mb}M

echo "== disk image"
# The bootloader (sectors 64-32767) must lie outside the GPT's usable range: systemd-repart discards free
# space it finds there when it grows the root partition on first boot.
img=$work/disk.img
truncate -s $((16 + boot_mb + root_mb + 1))M $img
sfdisk -q $img <<TABLE
label: gpt
first-lba: 32768
start=16MiB, size=${boot_mb}MiB, type=ebd0a0a2-b9e5-4433-87c0-68b6b72699c7, uuid=$BOOT_UUID, name=boot, attrs=LegacyBIOSBootable
start=$((16 + boot_mb))MiB, size=${root_mb}MiB, type=$ROOT_TYPE, uuid=$ROOT_UUID, name=root
TABLE
dd if="cache/$DEVICE_NAME/uboot.bin" of=$img bs=512 seek=64 conv=notrunc status=none
dd if=$work/boot.img of=$img bs=1M seek=16 conv=notrunc status=none
dd if=$work/root.img of=$img bs=1M seek=$((16 + boot_mb)) conv=notrunc status=none
sfdisk -l $img
cp --sparse=always $img "out/$DEVICE_NAME/duodeck-$DEVICE_NAME.img"
ls -l "out/$DEVICE_NAME/duodeck-$DEVICE_NAME.img"
