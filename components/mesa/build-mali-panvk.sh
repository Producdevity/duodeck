#!/bin/bash
# Builds JimVulkan/mali-panvk (MIT; a Mesa 27.0.0-devel subset whose PanVK emulates geometry shaders, transform
# feedback and tessellation on Bifrost) as a Linux arm64 Vulkan driver for Panfrost's kernel driver, as a DuoDeck
# component: out/components/mesa-mpanvk-<commit>.tar.xz. Vulkan only; OpenGL stays on the system Mesa.
#   components/mesa/build-mali-panvk.sh [commit]     default 58f2c55854bd48b18df756edb11f187af9cd2fde
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
cd "$root"
COMMIT=${1:-58f2c55854bd48b18df756edb11f187af9cd2fde}
docker image inspect duodeck-alarm-base >/dev/null 2>&1 || { echo "run packages/duodeck-mesa-nollvm/build.sh first"; exit 1; }

src=cache/mali-panvk/src
[ -d "$src/.git" ] || { mkdir -p cache/mali-panvk; git clone -q https://github.com/JimVulkan/mali-panvk.git "$src"; }
git -C "$src" cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C "$src" fetch -q origin
git -C "$src" checkout -q --detach "$COMMIT"
# The fork dropped Mesa's src/x11, src/loader and some of include/, which the X11 WSI needs (Wine games draw through
# X11). They come unchanged from the upstream Mesa commit the fork is based on; the fork's own headers win.
MESA_BASE=e5b5cbcf05da6c60c8db6f828f13a245b4fa7984
mesa=cache/mesa/src
git -C "$mesa" cat-file -e "$MESA_BASE^{commit}" 2>/dev/null || git -C "$mesa" fetch -q origin "$MESA_BASE"
rm -rf cache/mali-panvk/graft && mkdir -p cache/mali-panvk/graft
git -C "$mesa" archive "$MESA_BASE" src/x11 src/loader include | tar -x -C cache/mali-panvk/graft
name=mesa-mpanvk-${COMMIT:0:8}
mkdir -p out/components cache/mali-panvk/pacman
rm -rf "out/components/$name"
docker run --rm --platform linux/arm64 -v "$root/$src:/src:ro" -v "$root/cache/mali-panvk/graft:/graft:ro" -v "$root/out/components:/out" \
  -v "$root/cache/mali-panvk/pacman:/var/cache/pacman/pkg" \
  -e NAME="$name" -e COMMIT="$COMMIT" -e MESA_BASE="$MESA_BASE" duodeck-alarm-base bash -euo pipefail -c '
  sed -i -e "/^\[options\]/a DisableSandbox" -e "s/^CheckSpace/#CheckSpace/" /etc/pacman.conf
  pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Rdd --noconfirm linux-aarch64 >/dev/null 2>&1 || true
  pacman -Syu --noconfirm --needed base-devel git clang libclc llvm meson python-mako python-packaging python-ply \
    python-pycparser python-yaml spirv-llvm-translator spirv-tools wayland-protocols xorgproto glslang \
    libxrandr expat libdrm libx11 libxcb libxext libxshmfence libxxf86vm wayland zlib zstd >/dev/null
  cp -a /src /m && cp -a /graft/src/x11 /graft/src/loader /m/src/ && cp -rn /graft/include/. /m/include/ && cd /m
  meson setup build-tools --buildtype=release --wrap-mode=nodownload \
    -D gallium-drivers= -D vulkan-drivers=panfrost -D platforms= -D glx=disabled -D egl=disabled -D gbm=disabled \
    -D gles1=disabled -D gles2=disabled -D llvm=enabled -D mesa-clc=enabled -D precomp-compiler=enabled \
    -D tools= -D video-codecs= -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled
  meson compile -C build-tools src/compiler/clc/mesa_clc src/compiler/spirv/vtn_bindgen2 src/panfrost/clc/panfrost_compile
  mkdir -p /tools
  cp build-tools/src/compiler/clc/mesa_clc build-tools/src/compiler/spirv/vtn_bindgen2 build-tools/src/panfrost/clc/panfrost_compile /tools/
  PATH=/tools:$PATH meson setup build --prefix=/opt/mesa-mpanvk --libdir=lib --buildtype=release \
    --wrap-mode=nodownload -D b_ndebug=true -D llvm=disabled -D mesa-clc=system -D precomp-compiler=system \
    -D gallium-drivers= -D vulkan-drivers=panfrost -D vulkan-layers= -D platforms=x11,wayland \
    -D glx=disabled -D egl=disabled -D gbm=disabled -D gles1=disabled -D gles2=disabled -D opengl=false \
    -D video-codecs= -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled -D perfetto=false \
    -D android-libbacktrace=disabled -D build-tests=false -D tools=
  ninja -C build src/panfrost/vulkan/libvulkan_panfrost.so
  out=/out/$NAME
  mkdir -p $out/lib $out/share/vulkan/icd.d
  cp build/src/panfrost/vulkan/libvulkan_panfrost.so $out/lib/
  strip --strip-unneeded $out/lib/libvulkan_panfrost.so
  api=$(grep -o "\"api_version\": *\"[0-9.]*\"" build/src/panfrost/vulkan/panfrost_devenv_icd.*.json | head -1 || true)
  printf "{\n  \"ICD\": {\n    %s,\n    \"library_path\": \"libvulkan_panfrost.so\"\n  },\n  \"file_format_version\": \"1.0.1\"\n}\n" "${api:-\"api_version\": \"1.4.0\"}" > $out/share/vulkan/icd.d/panfrost_icd.json
  install -Dm644 LICENSE $out/LICENSE
  install -Dm644 THIRD_PARTY_NOTICES.md $out/THIRD_PARTY_NOTICES.md
  printf "JimVulkan/mali-panvk %s, https://github.com/JimVulkan/mali-panvk (MIT; new files carry Copyright XclipseTools, commits by JimVulkan and Alphahh1998)\nsrc/x11, src/loader and missing include/ headers from Mesa %s\n" "$COMMIT" "$MESA_BASE" > $out/SOURCE
  printf "{\"kind\": \"mesa\", \"version\": \"%s\", \"name\": \"mali-panvk %s\", \"source\": \"mesa-mpanvk\", \"channel\": \"nightly\", \"upstream_version\": \"%s\", \"build\": \"%s\"}\n" \
    "$NAME" "${COMMIT:0:8}" "${COMMIT:0:8}" "$COMMIT" > $out/duodeck-component.json
  readelf -d $out/lib/libvulkan_panfrost.so | grep NEEDED
  find $out -type f | sort
  chown -R '"$(id -u):$(id -g)"' $out
'
COPYFILE_DISABLE=1 tar --no-xattrs -C out/components -cJf "out/components/$name.tar.xz" "$name"
rm -rf "out/components/$name"
shasum -a 256 "out/components/$name.tar.xz"
