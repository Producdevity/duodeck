#!/bin/bash
# Builds kernel.org Linux with ROCKNIX's patches and config for a device, plus the device's config fragment
# and patches.
#   tools/build-kernel.sh [device]     output in out/<device>/kernel/
# Runs itself in an arm64 Debian container. The source tree lives in a Docker volume: macOS filesystems are
# case-insensitive, which the kernel tree does not survive.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_NAME=${1:-anbernic-rg-ds}
. "devices/$DEVICE_NAME/device.conf"

if [ ! -f /.dockerenv ]; then
  docker build -q --platform linux/arm64 -t duodeck-kernel-builder -f kernel/Dockerfile kernel >/dev/null
  mkdir -p "out/$DEVICE_NAME"
  exec docker run --rm --platform linux/arm64 -e JOBS -v "$PWD:/src:ro" -v "$PWD/out/$DEVICE_NAME:/out" \
    -v "duodeck-kernel-$DEVICE_NAME:/work" duodeck-kernel-builder /src/tools/build-kernel.sh "$DEVICE_NAME"
fi

ROOT=$PWD
WORK=/work
OUT=/out/kernel
tarball=$WORK/linux-$KERNEL_VERSION.tar.xz
step() { echo "== $(date +%H:%M:%S) $*"; }

step "kernel.org $KERNEL_VERSION"
[ -f "$tarball" ] || { curl -fL --retry 3 -o "$tarball.part" \
  "https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_VERSION%%.*}.x/linux-$KERNEL_VERSION.tar.xz"; mv "$tarball.part" "$tarball"; }
echo "$KERNEL_SHA256  $tarball" | sha256sum -c -
rm -rf "$WORK/linux" && mkdir "$WORK/linux"
tar -xf "$tarball" -C "$WORK/linux" --strip-components=1

step "ROCKNIX at $ROCKNIX_COMMIT"
[ -d "$WORK/rocknix/.git" ] || git clone -q --filter=blob:none --no-checkout \
  https://github.com/ROCKNIX/distribution "$WORK/rocknix"
git -C "$WORK/rocknix" sparse-checkout set --no-cone /projects/ROCKNIX/packages/linux/patches \
  "/projects/ROCKNIX/devices/$ROCKNIX_SOC" /projects/ROCKNIX/packages/linux-drivers/generic-dsi
git -C "$WORK/rocknix" checkout -qf "$ROCKNIX_COMMIT"
RK=$WORK/rocknix/projects/ROCKNIX
SOC=$RK/devices/$ROCKNIX_SOC

step "patches"
# Same order as ROCKNIX's scripts/unpack for this SoC: PKG_PATCH_DIRS from its linux package, then the device's.
common=$RK/packages/linux/patches
for dir in "$common/mainline" "$common/$ROCKNIX_SOC" "$common/default" "$common/mainline-rockchip" \
           "$common/7.2.6" "$SOC/patches/linux"; do
  [ -d "$dir" ] || continue
  for p in "$dir"/*.patch; do
    echo "${p#"$RK"/}"
    if grep -qE '^GIT binary patch$|^rename from|^rename to' "$p"; then apply=(git -C "$WORK/linux" apply -p1)
    else apply=(patch -d "$WORK/linux" -p1 --no-backup-if-mismatch -s); fi
    sed -e "s#@TARGET_CPU@#$KERNEL_CPU#g" -e "s#@DEVICE@#$ROCKNIX_SOC#g" "$p" | "${apply[@]}"
  done
done
cp "$RK/packages/linux-drivers/generic-dsi/sources/panel-generic-dsi.c" "$WORK/linux/drivers/gpu/drm/panel/"
echo 'obj-y += panel-generic-dsi.o' >> "$WORK/linux/drivers/gpu/drm/panel/Makefile"
cp -a "$SOC/linux/dts/." "$WORK/linux/arch/arm64/boot/dts/"
for p in "$ROOT/devices/$DEVICE_NAME/patches"/*.patch; do
  [ -f "$p" ] || continue
  echo "${p#"$ROOT"/}"
  patch -d "$WORK/linux" -p1 --no-backup-if-mismatch -s < "$p"
done

step "configuration"
cd "$WORK/linux"
# The config builds the wireless regulatory database into the kernel, as ROCKNIX does. Debian's "-upstream"
# files carry the signature the kernel trusts.
mkdir external-firmware
cp /lib/firmware/regulatory.db-upstream external-firmware/regulatory.db
cp /lib/firmware/regulatory.db.p7s-upstream external-firmware/regulatory.db.p7s
cp "$SOC/linux/linux.aarch64.conf" .config
scripts/config --set-str EXTRA_FIRMWARE "regulatory.db regulatory.db.p7s" \
  --set-str EXTRA_FIRMWARE_DIR external-firmware
fragment=$ROOT/devices/$DEVICE_NAME/kernel.config
scripts/kconfig/merge_config.sh -m .config "$fragment" >/dev/null
make olddefconfig </dev/null >/dev/null
missing=0
while IFS= read -r line; do
  case $line in
    CONFIG_*) grep -qxF "$line" .config || { echo "did not stick: $line"; missing=1; } ;;
    "# CONFIG_"*" is not set") opt=${line#\# }; opt=${opt% is not set}
      ! grep -q "^$opt=" .config || { echo "still set: $opt"; missing=1; } ;;
  esac
done < "$fragment"
[ "$missing" = 0 ]

step "build"
DTC_FLAGS=-@ make -j"${JOBS:-$(nproc)}" Image modules "$DTB"

step "install into out/"
rm -rf "$OUT" "$WORK/modules" && mkdir -p "$OUT"
cp arch/arm64/boot/Image "$OUT/Image"
cp "arch/arm64/boot/dts/$DTB" "$OUT/"
cp .config "$OUT/config"
make INSTALL_MOD_PATH="$WORK/modules" INSTALL_MOD_STRIP=1 modules_install >/dev/null
cp include/config/kernel.release "$OUT/release"
rm -f "$WORK"/modules/lib/modules/*/build
# a tarball: some module names differ only in case, which macOS filesystems cannot hold side by side
tar -C "$WORK/modules/lib/modules" --owner=0 --group=0 -cf "$OUT/modules.tar" .
step "done: $(cat "$OUT/release")"
