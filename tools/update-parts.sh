#!/bin/bash
# The parts of an image that system updates need (docs/updates.md), used by tools/build-image.sh:
#   tools/update-parts.sh pristine ROOT        ROOT/usr/share/duodeck/update/pristine: what the image ships in the
#                                              places an update carries over, so that only device changes are carried
#   tools/update-parts.sh initrd ROOT OUT      the update installer as an initramfs; the kernel unpacks only
#                                              uncompressed or LZO archives. Needs Debian's busybox-static and cpio.
set -euo pipefail
case ${1:-} in
pristine)
  root=$2
  install -d "$root/usr/share/duodeck/update"
  (cd "$root" && find etc var/lib root -type f -print0 | sort -z | xargs -0 -r sha256sum | sed 's/^\([0-9a-f]*\)  /\1\t/'
    find etc var/lib root -type l -printf 'link:%l\t%p\n' | sort) > "$root/usr/share/duodeck/update/pristine"
  ;;
initrd)
  root=$2 out=$3 tmp=$(mktemp -d)
  install -d "$tmp/bin"
  cp /bin/busybox "$tmp/bin/busybox"
  cp "$root"/usr/lib/duodeck/update/{init,keep,extlinux.awk} "$tmp/"
  (cd "$tmp" && find . | sort | cpio -o -H newc -R 0:0 --quiet) > "$out"
  rm -rf "$tmp"
  ;;
*)
  sed -n '2,7s/^# \{0,1\}//p' "$0"
  exit 2
  ;;
esac
