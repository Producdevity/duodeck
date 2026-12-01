#!/bin/bash
# Runs in an Arch Linux ARM aarch64 container (build.sh). Unpacks the armv7h packages of roots.txt (and the libraries
# their ELF files need) into /w/root, drops everything but the shared libraries and what they load, and moves
# usr/lib to usr/lib32, where PortMaster and the CFWs it supports look for 32-bit libraries.
#   /recipe  packages/duodeck-armhf (read-only)
#   /out     result: /out/stage (the package's file tree) and /out/armhf.packages.txt
set -euo pipefail
sed -i -e '/^\[options\]/a DisableSandbox' -e 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman-key --init >/dev/null 2>&1
pacman-key --populate archlinuxarm >/dev/null 2>&1
pacman -Syu --noconfirm --needed binutils patchelf python >/dev/null

root=/w/root
rm -rf /w /out/stage
mkdir -p $root/var/lib/pacman /w/cache /out
P=(pacman --config /recipe/armhf.conf --root $root --dbpath $root/var/lib/pacman --gpgdir /etc/pacman.d/gnupg
   --cachedir /w/cache --noconfirm --noscriptlet)
"${P[@]}" -Sy >/dev/null
"${P[@]}" -Fy >/dev/null
"${P[@]}" -Sdd $(grep -v '^#' /recipe/roots.txt)

# Libraries nothing here needs, whose own dependencies (glib, libxml2 and ICU) would come with them
prune() {
  rm -rf $root/usr/lib/libxkbregistry* $root/usr/lib/libpulse-mainloop-glib* $root/usr/lib/libpulsedsp* \
    $root/usr/lib/pulseaudio/libpulsedsp* $root/usr/lib/libdrm_* $root/usr/lib/libharfbuzz-{gobject,icu,subset}* \
    $root/usr/lib/mpg123 $root/usr/lib/libout123* $root/usr/lib/libsyn123*
}
needs() { # the sonames the unpacked ELF files need and the sysroot lacks, with one file that needs each
  cd $root/usr/lib
  find . -type f -name '*.so*' -not -path './python*' -not -path './gconv/*' | while read -r f; do
    readelf -d "$f" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | while read -r so; do
      [ -e "$so" ] || [ -e "$(dirname "$f")/$so" ] || [ -e "pulseaudio/$so" ] || echo "$so $f"
    done
  done | sort -u -k1,1
}
prune
for round in 1 2 3 4 5 6 7 8 9 10; do
  missing=$(needs)
  [ -n "$missing" ] || break
  echo "round $round:"; echo "$missing" | sed 's/^/  /'
  pkgs=""
  for so in $(echo "$missing" | awk '{print $1}'); do
    p=$("${P[@]}" -Fx "^usr/lib/${so//./\\.}\$" | awk 'NR==1 { split($5, a, "/"); print a[2] }')
    if [ -z "$p" ]; then echo "no package provides $so" >&2; exit 1; fi
    pkgs="$pkgs $p"
  done
  "${P[@]}" -Sdd --needed $(echo $pkgs | tr ' ' '\n' | sort -u)
  prune
done

# Keep the libraries of the wanted packages and what they need; the packages that came only to provide a soname
# bring files nothing loads (glib2's gio, systemd's tools, ...)
pacman --dbpath $root/var/lib/pacman -Ql >/w/ql.txt
python3 -I /recipe/reach.py $root /w/ql.txt $(grep -v '^#' /recipe/roots.txt)
# Static archives, startup objects and the systemd NSS modules are not loaded by anything
find $root/usr/lib -type f \( -name '*.a' -o -name '*.o' \) -delete
rm -f $root/usr/lib/libnss_{systemd,mymachines,myhostname,resolve}.so*
cd $root/usr/lib
rm -rf cmake pkgconfig girepository-1.0 locale systemd sysusers.d tmpfiles.d dbus-1.0 audit ossl-modules
rm -f libc.so libgcc_s.so libgcc_s_asneeded.so
cd /
find $root/usr/lib -type d -empty -delete

# Package list for the licence and source notice
pacman --dbpath $root/var/lib/pacman -Qi 2>/dev/null | awk -F': ' '/^Name/ {n=$2} /^Version/ {v=$2} /^Licenses/ {l=$2} /^$/ { if (n) print n "\t" v "\t" l; n="" }' | sort >/out/armhf.packages.txt

# The file tree of the package: libraries in /usr/lib32, the loader also where PT_INTERP names it
stage=/out/stage
mkdir -p $stage/usr/lib $stage/usr/share/licenses/duodeck-armhf
cp -a $root/usr/lib $stage/usr/lib32
ln -s ../lib32/ld-linux-armhf.so.3 $stage/usr/lib/ld-linux-armhf.so.3
for d in $root/usr/share/licenses/*; do [ -d "$d" ] && cp -a "$d" $stage/usr/share/licenses/duodeck-armhf/; done
du -sh $stage/usr/lib32
