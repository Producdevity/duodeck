#!/bin/bash
# Checks a built image without booting it: layout, no keys or per-device secrets, locked accounts, the services a
# first boot needs, and sizes. Writes the image's package list (name version pkgbase) next to the image.
#   tools/verify-image.sh <image> [version]     version defaults to dev; a release image must have no SSH key
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f /.dockerenv ]; then
  img=$1 version=${2:-dev}
  [ -f "$img" ] || { echo "no image at $img"; exit 1; }
  docker build -q --platform linux/arm64 -t duodeck-image-builder -f kernel/Dockerfile.image kernel >/dev/null
  dir=$(cd "$(dirname "$img")" && pwd)
  exec docker run --rm --platform linux/arm64 --memory 2g -v "$PWD:/src:ro" -v "$dir:/img" -w /src \
    duodeck-image-builder tools/verify-image.sh "/img/$(basename "$img")" "$version"
fi

img=$1 version=$2
fails=0
ok() { echo "ok    $*"; }
fail() { echo "FAIL  $*"; fails=$((fails + 1)); }
check() { # description command...
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$d"; else fail "$d"; fi
}

echo "== layout"
sfdisk -d "$img" | grep -E '^(label|first-lba)|start='
parts=$(sfdisk -J "$img" | grep -c '"node"')
[ "$parts" = 2 ] && ok "two partitions" || fail "$parts partitions, expected 2"
[ "$(dd if="$img" bs=512 skip=64 count=1 status=none | head -c 4)" = RKNS ] && ok "bootloader at sector 64" ||
  fail "no Rockchip loader at sector 64"
read -r boot_start boot_size < <(sfdisk -d "$img" | sed -n 's/.*start= *\([0-9]*\), size= *\([0-9]*\).*name="boot".*/\1 \2/p')
read -r root_start root_size < <(sfdisk -d "$img" | sed -n 's/.*start= *\([0-9]*\), size= *\([0-9]*\).*name="root".*/\1 \2/p')
work=/tmp/verify
mkdir -p $work/root
dd if="$img" of=$work/boot.img bs=512 skip="$boot_start" count="$boot_size" status=none
dd if="$img" of=$work/root.img bs=512 skip="$root_start" count="$root_size" status=none
debugfs -R "rdump / $work/root" $work/root.img 2>/dev/null
r=$work/root

echo "== boot partition"
mdir -/ -b -i $work/boot.img :: | sed 's#^::/##' | sort > $work/boot.list
check "label DUODECK" sh -c "mlabel -s -i $work/boot.img :: | grep -q DUODECK"
for f in KERNEL extlinux/extlinux.conf known-good/KERNEL update/initrd wifi.txt.example; do
  grep -qx "$f" $work/boot.list && ok "boot: $f" || fail "boot: $f missing"
done
for f in wifi.txt authorized_keys bootlog.txt; do
  grep -qx "$f" $work/boot.list && fail "boot: $f must not be in an image" || ok "boot: no $f"
done

echo "== access"
if [ -s $r/root/.ssh/authorized_keys ]; then
  [ "$version" = dev ] && ok "dev image: root has an SSH key" || fail "release image has /root/.ssh/authorized_keys"
else
  ok "no SSH key for root"
fi
ls $r/etc/ssh/ssh_host_* >/dev/null 2>&1 && fail "SSH host keys in the image" || ok "no SSH host keys"
check "sshd waits for a key" grep -q 'ConditionFileNotEmpty=/root/.ssh/authorized_keys' \
  $r/etc/systemd/system/sshd.service.d/duodeck.conf
check "sshd: keys only" grep -qx 'PasswordAuthentication no' $r/etc/ssh/sshd_config.d/10-duodeck.conf
bad=$(awk -F: '$2 != "" && $2 !~ /^[!*]/ { print $1 }' $r/etc/shadow)
[ -z "$bad" ] && ok "every account is locked or has no password" || fail "accounts with a password: $bad"
empty=$(awk -F: '$2 == "" { print $1 }' $r/etc/shadow)
[ -z "$empty" ] && ok "no account with an empty password" || fail "accounts with an empty password: $empty"
find $r/home -mindepth 2 -name authorized_keys | grep -q . && fail "authorized_keys under /home" || ok "nothing under /home/*/.ssh"

echo "== per-device state"
[ ! -s $r/etc/machine-id ] && ok "machine-id empty" || fail "machine-id is set"
for p in var/lib/systemd/random-seed var/lib/systemd/credential.secret var/lib/NetworkManager/secret_key \
         etc/pacman.d/gnupg; do
  [ -e "$r/$p" ] && fail "/$p in the image" || ok "no /$p"
done
for d in var/lib/iwd etc/NetworkManager/system-connections var/log/journal var/lib/bluetooth; do
  n=$({ find "$r/$d" -mindepth 1 2>/dev/null || true; } | wc -l)
  [ "$n" = 0 ] && ok "/$d empty" || fail "/$d has $n entries"
done
find $r -path $r/proc -prune -o \( -name '*.pem' -o -name 'id_rsa' -o -name 'id_ed25519' \) -path '*/root/*' -print |
  grep -q . && fail "private keys under /root" || ok "no private keys under /root"

echo "== first boot"
release=$(cat $r/etc/duodeck-release 2>/dev/null || true)
[ "$release" = "$version" ] && ok "/etc/duodeck-release is $version" || fail "/etc/duodeck-release is '$release', expected $version"
for u in sshd.service iwd.service NetworkManager.service systemd-resolved.service systemd-timesyncd.service \
         bluetooth.service steam-session.service duodeck-wifi.service duodeck-ssh-keys.service \
         duodeck-pacman-init.service inputplumber.service inputplumber-suspend.service duodeck-components-tools.service \
         duodeck-zram-recompress.service duodeck-gpu-clock.path duodeck-power.service duodeck-power.path duodeck-bootlog.timer \
         duodeck-components-update.timer duodeck-emulators-update.timer duodeck-update.path duodeck-update-check.timer \
         duodeck-update-boot.service; do
  compgen -G "$r/etc/systemd/system/*.wants/$u" >/dev/null && ok "enabled: $u" || fail "not enabled: $u"
done
check "update: list of shipped files" test -s $r/usr/share/duodeck/update/pristine
check "suspend uses s2idle" grep -qx 'MemorySleepMode=s2idle' $r/etc/systemd/sleep.conf.d/50-duodeck.conf
check "systemd's own suspend unit" test ! -e $r/etc/systemd/system/systemd-suspend.service
check "sleep hook" test -x $r/usr/lib/systemd/system-sleep/duodeck
check "fstab: /home does not stop the boot" grep -Eq '^PARTLABEL=duodeck-home /home ext4 [^ ]*nofail' $r/etc/fstab
check "repart: root" grep -q 'Type=root-arm64' $r/etc/repart.d/50-root.conf
check "repart: home" grep -q 'Label=duodeck-home' $r/etc/repart.d/60-home.conf
check "fstab: /home" grep -q '^PARTLABEL=duodeck-home /home ext4' $r/etc/fstab
check "steam's home on /home" grep -q '/home/steam' $r/usr/lib/tmpfiles.d/duodeck-home.conf
check "polkit: steam may use NetworkManager" test -f $r/etc/polkit-1/rules.d/50-duodeck-networkmanager.rules
check "Steam's time zone setting" test -x $r/usr/bin/steamos-polkit-helpers/steamos-set-timezone
check "polkit: steam may set the time zone" grep -q timedate1.set-timezone $r/etc/polkit-1/rules.d/50-duodeck-session.rules
check "first-start screen" test -f $r/usr/share/duodeck/setup/main.lua
check "LÖVE" test -x $r/usr/bin/love
check "Steam installer" test -x $r/usr/local/bin/duodeck-steam-install
tool=$r/usr/share/steam/compatibilitytools.d/duodeck-proton
check "DuoDeck's Proton is a Steam tool" grep -q '"duodeck-proton"' $tool/compatibilitytool.vdf
check "DuoDeck's Proton loads the image's user_settings.py" cmp $tool/user_settings.py $r/usr/lib/duodeck/proton/user_settings.py
check "DuoDeck's Proton has Sarek's dxgi" cmp $tool/files/lib/wine/dxvk/aarch64-windows/dxgi.dll $r/usr/share/duodeck/dxvk-sarek/arm64ec/dxgi.dll

echo "== licences"
[ -e $r/home/steam/.local/share/Steam ] && fail "Steam client files in the image" || ok "no Steam client files"
find $r -iname '*motiva*' | grep -q . && fail "Motiva font files in the image" || ok "no Motiva fonts"
check "glibc version for the source archive" test -s $r/usr/share/duodeck/duodeck-screenshot.debian.tsv

echo "== packages"
for d in $r/var/lib/pacman/local/*/; do
  awk '/^%NAME%/ { getline; n = $0 } /^%VERSION%/ { getline; v = $0 } /^%BASE%/ { getline; b = $0 }
    END { print n, v, (b ? b : n) }' "$d/desc"
done | sort > "${img%.img}.packages.txt"
echo "$(wc -l < "${img%.img}.packages.txt") packages in $(basename "${img%.img}").packages.txt"

echo "== sizes"
img_mb=$(($(stat -c %s "$img") / 1048576))
used_mb=$(du -sm $r | cut -f1)
cap_gib=$(sed -n 's/^SizeMaxBytes=\([0-9]*\)G$/\1/p' $r/etc/repart.d/50-root.conf 2>/dev/null || true)
if [ -n "$cap_gib" ]; then
  [ $((used_mb * 2)) -le $((cap_gib * 1024)) ] && ok "root uses ${used_mb} MiB, under half of its ${cap_gib} GiB cap" ||
    fail "root uses ${used_mb} MiB, more than half of its ${cap_gib} GiB cap"
fi
echo "image ${img_mb} MiB, root partition $((root_size / 2048)) MiB with ${used_mb} MiB used, boot $((boot_size / 2048)) MiB"

echo
[ "$fails" = 0 ] && echo "all checks passed" || { echo "$fails checks failed"; exit 1; }
