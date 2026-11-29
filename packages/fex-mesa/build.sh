#!/bin/sh
# Builds the x86_64 and i686 Mesa for the x86 root of Steam's FEX tool (tools/build-fex-rootfs.sh): OpenGL, EGL and
# GBM with Panfrost as the only driver, so an x86 program draws on the GPU or fails at start. Arch's x86 Mesa also
# carries llvmpipe and softpipe, which take over when Panfrost does not load.
# Cross-compiled with clang on an arm64 host in Docker against an x86 root from the same Arch Linux Archive snapshot
# as the FEX root; nothing x86 runs. Same source and patches as packages/mesa. Panfrost's internal shaders need
# compilers built with LLVM (mesa_clc, vtn_bindgen2, panfrost_compile); they are built for arm64 first, as in
# packages/duodeck-mesa-nollvm.
# Output: out/fex-rootfs/fex-mesa-x86.tar (usr/lib and usr/lib32).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
. "$root/fex-rootfs/fex-rootfs.conf"
tarball=$root/cache/alarm.tar.gz
[ -f "$tarball" ] || { echo "run tools/fetch.sh first"; exit 1; }
base=duodeck-alarm:$(shasum -a 256 "$tarball" | cut -c1-12)
docker image inspect "$base" >/dev/null 2>&1 || docker import --platform linux/arm64 "$tarball" "$base"
mkdir -p "$root/out/fex-rootfs" "$root/cache/fex-pacman"

docker run --rm --platform linux/arm64 -v "$here:/recipe:ro" -v "$root/packages/mesa:/mesa:ro" \
  -v "$root/fex-rootfs:/fexsrc:ro" -v "$root/cache/fex-pacman:/cache" -v "$root/out/fex-rootfs:/out" \
  -e SNAPSHOT="$ARCH_SNAPSHOT" "$base" bash -euo pipefail -c '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Rdd --noconfirm linux-aarch64 >/dev/null
  pacman -Syu --noconfirm --needed base-devel archlinux-keyring clang lld llvm libclc spirv-llvm-translator \
    spirv-tools glslang meson python-mako python-packaging python-ply python-pycparser python-yaml cbindgen \
    wayland-protocols xorgproto libdrm expat zlib zstd wayland >/dev/null

  # the x86 headers and libraries Mesa builds against, checked with Arch'"'"'s packager keys
  keys=/tmp/arch-gnupg
  pacman-key --gpgdir $keys --init >/dev/null 2>&1 && pacman-key --gpgdir $keys --populate archlinux >/dev/null 2>&1
  sysroot=/sysroot
  mkdir -p $sysroot/var/lib/pacman
  sed -e "s|@SNAPSHOT@|$SNAPSHOT|" -e "/^NoExtract/d" /fexsrc/pacman.conf >/tmp/pacman.conf
  pacman --config /tmp/pacman.conf --gpgdir $keys --root $sysroot --dbpath $sysroot/var/lib/pacman \
    --cachedir /cache --logfile /dev/null --noscriptlet --noconfirm -Sy \
    glibc lib32-glibc gcc lib32-gcc-libs linux-api-headers libdrm lib32-libdrm expat lib32-expat zlib lib32-zlib \
    zstd lib32-zstd libx11 lib32-libx11 libxcb lib32-libxcb libxext lib32-libxext libxfixes lib32-libxfixes \
    libxshmfence lib32-libxshmfence libxxf86vm lib32-libxxf86vm libxrandr lib32-libxrandr wayland lib32-wayland \
    libglvnd lib32-libglvnd spirv-tools lib32-spirv-tools xorgproto wayland-protocols >/dev/null

  cd /tmp
  # quiet <log> <command...>: the command'"'"'s output goes to a log that is shown when it fails
  quiet() { local l=$1; shift; "$@" >"$l" 2>&1 || { tail -n 60 "$l" >&2; exit 1; }; }
  ver=26.3.1
  curl -fsSL -o mesa.tar.xz https://archive.mesa3d.org/mesa-$ver.tar.xz
  echo "4e4e438eac7b840a9383988cbb7c08dad8041da544b9319fc26d319fa7348961  mesa.tar.xz" | sha256sum -c --quiet
  tar xf mesa.tar.xz
  for p in /mesa/*.patch; do patch -d mesa-$ver -Np1 -s <"$p"; done
  echo "$ver-duodeck-fex" >mesa-$ver/VERSION

  quiet /tmp/tools-setup.log meson setup mesa-$ver build-tools --buildtype=release --wrap-mode=nodownload \
    -D gallium-drivers=panfrost -D vulkan-drivers= -D platforms= -D glx=disabled -D egl=disabled -D gbm=disabled \
    -D opengl=false -D gles1=disabled -D gles2=disabled -D llvm=enabled -D mesa-clc=enabled \
    -D precomp-compiler=enabled -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled
  quiet /tmp/tools-build.log meson compile -C build-tools mesa_clc vtn_bindgen2 panfrost_compile
  mkdir -p tools
  cp build-tools/src/compiler/clc/mesa_clc build-tools/src/compiler/spirv/vtn_bindgen2 \
    build-tools/src/panfrost/clc/panfrost_compile tools/

  for arch in x86_64 i686; do
    case $arch in
      x86_64) m=; libdir=lib; family=x86_64;;
      i686) m="@-m32@, @-msse2@, @-mfpmath=sse@,"; libdir=lib32; family=x86;;
    esac
    # meson machine files take single-quoted strings only; @ stands in for them here
    tr @ "\047" >cross-$arch.ini <<EOF
[binaries]
c = [@clang@, @--target=x86_64-pc-linux-gnu@, $m @--sysroot=$sysroot@]
cpp = [@clang++@, @--target=x86_64-pc-linux-gnu@, $m @--sysroot=$sysroot@]
c_ld = @lld@
cpp_ld = @lld@
ar = @llvm-ar@
strip = @llvm-strip@
pkg-config = @pkg-config@

[properties]
sys_root = @$sysroot@
pkg_config_libdir = [@$sysroot/usr/$libdir/pkgconfig@, @$sysroot/usr/share/pkgconfig@]

[host_machine]
system = @linux@
cpu_family = @$family@
cpu = @$arch@
endian = @little@
EOF
    PATH=/tmp/tools:$PATH quiet /tmp/$arch-setup.log meson setup mesa-$ver build-$arch --cross-file cross-$arch.ini --prefix=/usr \
      --libdir=$libdir --sysconfdir=/etc --buildtype=plain --wrap-mode=nodownload -D c_args=-O2 -D cpp_args=-O2 \
      -D b_ndebug=true -D b_pie=true -D llvm=disabled -D mesa-clc=system -D precomp-compiler=system \
      -D gallium-drivers=panfrost -D vulkan-drivers= -D vulkan-layers= \
      -D platforms=x11,wayland -D glx=dri -D egl=enabled -D gbm=enabled -D glvnd=enabled \
      -D gallium-va=disabled -D video-codecs= -D gallium-rusticl=false -D teflon=false \
      -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled -D android-libbacktrace=disabled \
      -D build-tests=false -D tools= -D html-docs=disabled
    quiet /tmp/$arch-build.log meson compile -C build-$arch
    quiet /tmp/$arch-install.log meson install -C build-$arch --destdir /tmp/dest --no-rebuild
  done
  cd /tmp/dest
  rm -rf usr/include usr/lib/pkgconfig usr/lib32/pkgconfig
  find usr -name "*.so*" -type f -exec llvm-strip --strip-unneeded {} +
  if find usr -name "*.so*" -type f -exec llvm-readelf -d {} + | grep -q "libLLVM"; then echo "LLVM was linked" >&2; exit 1; fi
  if find usr -name "libgallium*.so" -exec grep -l -a -E "llvmpipe|softpipe" {} + | grep -q .; then
    echo "a software rasteriser was built" >&2; exit 1
  fi
  install -Dm644 /tmp/mesa-$ver/docs/license.rst usr/share/licenses/duodeck-fex-mesa/license.rst
  tar --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -cf /out/fex-mesa-x86.tar usr
  tar tf /out/fex-mesa-x86.tar | grep -E "\.so|\.json" | sort
'
ls -l "$root/out/fex-rootfs/fex-mesa-x86.tar"
