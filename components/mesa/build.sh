#!/bin/bash
# Builds Mesa's Panfrost (OpenGL) and PanVK (Vulkan) as a DuoDeck component that a game can use instead of the system
# Mesa: out/components/mesa-<version>.tar.xz. Built in Arch Linux ARM (Docker on an arm64 host) against the same
# libraries as the system, without LLVM at run time (the recipe of packages/duodeck-mesa-nollvm).
#   components/mesa/build.sh main            newest commit on main
#   components/mesa/build.sh <commit|tag>    that commit or release tag, e.g. mesa-26.3.2
#   components/mesa/build.sh --duodeck <ref> the same with the patches of packages/mesa
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
cd "$root"
id=mesa title=Mesa
[ "${1:-}" = --duodeck ] && { id=mesa-duodeck title="Mesa (DuoDeck)"; shift; }
REF=${1:-main}

docker image inspect duodeck-alarm-base >/dev/null 2>&1 || { echo "run packages/duodeck-mesa-nollvm/build.sh first"; exit 1; }

src=cache/mesa/src
if [ ! -d "$src/.git" ]; then
  mkdir -p cache/mesa
  git clone --filter=blob:none --no-checkout https://gitlab.freedesktop.org/mesa/mesa.git "$src"
fi
git -C "$src" fetch --tags origin main
git -C "$src" checkout -q --detach "$( [ "$REF" = main ] && echo origin/main || echo "$REF")"
commit=$(git -C "$src" rev-parse HEAD)
base=$(cat "$src/VERSION")
case $REF in
  main) channel=nightly version="$base-$(git -C "$src" show -s --format=%cd --date=format:%Y%m%d HEAD)-${commit:0:8}" ;;
  *) channel=stable version=$base ;;
esac
name=$id-$version
patches=$(mktemp -d)
trap 'rm -rf "$patches"' EXIT
[ $id = mesa ] || cp packages/mesa/0*.patch "$patches/"
echo "building $name ($commit)"

mkdir -p out/components
rm -rf "out/components/$name"
docker run --rm --platform linux/arm64 -v "$root/$src:/src:ro" -v "$root/out/components:/out" \
  -v "$patches:/patches:ro" -e ID=$id -e TITLE="$title" -e NAME="$name" -e VERSION="$version" \
  -e COMMIT="$commit" -e CHANNEL="$channel" duodeck-alarm-base bash -euo pipefail -c '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1
  # The kernel package'"'"'s initramfs hook fails inside Docker
  pacman -Rdd --noconfirm linux-aarch64 >/dev/null 2>&1 || true
  pacman -Syu --noconfirm --needed base-devel git clang libclc llvm meson python-mako python-packaging python-ply \
    python-pycparser python-yaml spirv-llvm-translator spirv-tools wayland-protocols xorgproto glslang cbindgen \
    libxrandr expat libdrm libglvnd libx11 libxcb libxext libxshmfence libxxf86vm wayland zlib zstd >/dev/null
  git config --global --add safe.directory "*"
  git clone -q --shared /src /mesa && git -C /mesa checkout -q --detach "$COMMIT"
  cd /mesa
  for p in /patches/*.patch; do [ ! -e "$p" ] || patch -Np1 -i "$p"; done
  echo "$VERSION-duodeck" > VERSION
  # Kraid, Panfrost'"'"'s Rust compiler, only serves Valhall (Mali-G57 and later)
  extra=; grep -q "'"'"'panfrost-rust'"'"'" meson.options && extra="-D panfrost-rust=false"
  # Panfrost compiles its internal OpenCL C shaders at build time, which needs LLVM; the libraries do not
  meson setup build-tools --buildtype=release --wrap-mode=nodownload \
    -D gallium-drivers=panfrost -D vulkan-drivers= -D platforms= -D glx=disabled -D egl=disabled -D gbm=disabled \
    -D opengl=false -D gles1=disabled -D gles2=disabled -D llvm=enabled -D mesa-clc=enabled \
    -D precomp-compiler=enabled -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled $extra
  meson compile -C build-tools mesa_clc vtn_bindgen2 panfrost_compile
  mkdir -p /tools
  cp build-tools/src/compiler/clc/mesa_clc build-tools/src/compiler/spirv/vtn_bindgen2 build-tools/src/panfrost/clc/panfrost_compile /tools/
  PATH=/tools:$PATH LDFLAGS="-Wl,-rpath,\$ORIGIN:\$ORIGIN/.." meson setup build --prefix=/usr --libdir=lib \
    --sysconfdir=/etc --buildtype=release --wrap-mode=nodownload -D b_ndebug=true \
    -D llvm=disabled -D mesa-clc=system -D precomp-compiler=system \
    -D gallium-drivers=panfrost -D vulkan-drivers=panfrost -D vulkan-layers= \
    -D platforms=x11,wayland -D glx=dri -D egl=enabled -D gbm=enabled -D glvnd=enabled \
    -D gallium-va=disabled -D video-codecs= -D gallium-rusticl=false -D teflon=false \
    -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled -D android-libbacktrace=disabled \
    -D build-tests=false -D tools= -D html-docs=disabled $extra
  meson compile -C build
  DESTDIR=/pkg meson install -C build --no-rebuild >/dev/null
  if readelf -d /pkg/usr/lib/*.so* /pkg/usr/lib/*/*.so | grep -q libLLVM; then echo "LLVM was linked" >&2; exit 1; fi
  out=/out/$NAME
  mkdir -p $out/lib $out/share/vulkan/icd.d $out/share/glvnd/egl_vendor.d
  cp -a /pkg/usr/lib/*.so* $out/lib/
  for d in dri gbm; do [ -d /pkg/usr/lib/$d ] && cp -a /pkg/usr/lib/$d $out/lib/; done
  rm -f $out/lib/libgbm.so* $out/lib/libEGL_mesa.so $out/lib/libGLX_mesa.so $out/lib/libvulkan_panfrost.so.* 2>/dev/null || true
  cp /pkg/usr/share/vulkan/icd.d/panfrost_icd.*.json $out/share/vulkan/icd.d/panfrost_icd.json
  cp /pkg/usr/share/glvnd/egl_vendor.d/50_mesa.json $out/share/glvnd/egl_vendor.d/
  install -Dm644 docs/license.rst $out/LICENSE.rst
  printf "{\"kind\": \"mesa\", \"version\": \"%s\", \"name\": \"%s %s\", \"source\": \"%s\", \"channel\": \"%s\", \"upstream_version\": \"%s\", \"build\": \"%s\"}\n" \
    "$NAME" "$TITLE" "$VERSION" "$ID" "$CHANNEL" "$VERSION" "$COMMIT" > $out/duodeck-component.json
  find $out -type f | sort
  chown -R '"$(id -u):$(id -g)"' $out
'
COPYFILE_DISABLE=1 tar --no-xattrs -C out/components -cJf "out/components/$name.tar.xz" "$name"
rm -rf "out/components/$name"
shasum -a 256 "out/components/$name.tar.xz"
