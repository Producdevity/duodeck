#!/bin/bash
# Runs in the duodeck-armhf-cross container (build.sh). Cross-compiles Mesa's Panfrost OpenGL, GLES, EGL, GLX and GBM
# for 32-bit ARM with the patches DuoDeck's other Mesa packages carry, into /out/mesa (prefix /usr, libraries in
# /usr/lib32).
#   /recipe   packages/duodeck-armhf (read-only)
#   /packages packages/ (read-only), for the patches
#   /cache    downloads
#   /work     build tree
#   /out      result
set -euo pipefail
ver=26.3.1
sha=4e4e438eac7b840a9383988cbb7c08dad8041da544b9319fc26d319fa7348961
tar=/cache/mesa-$ver.tar.xz
[ -f "$tar" ] || { curl -fL -o "$tar.part" "https://archive.mesa3d.org/mesa-$ver.tar.xz" && mv "$tar.part" "$tar"; }
echo "$sha  $tar" | sha256sum -c -

rm -rf /work/src /work/build /out/mesa
mkdir -p /work/src /work/tools /out
tar -C /work/src -xf "$tar"
cd "/work/src/mesa-$ver"
# The Panfrost buffer fixes of packages/mesa and the ASTC mipmap fix of packages/duodeck-mesa-nollvm
for p in /packages/mesa/0001-*.patch /packages/mesa/0002-*.patch /packages/duodeck-mesa-nollvm/0001-*.patch; do
  echo "patch $p"; patch -Np1 <"$p"
done
echo "$ver-duodeck-armhf" >VERSION
cd /work

# Mesa's shader compilers run on the build machine; they are the only part that needs LLVM
export PATH=/usr/lib/llvm-19/bin:$PATH
if [ ! -x /work/tools/mesa_clc ]; then
  meson setup "src/mesa-$ver" build-tools --buildtype=release --wrap-mode=nodownload \
    -D gallium-drivers=panfrost -D vulkan-drivers= -D platforms= -D glx=disabled -D egl=disabled -D gbm=disabled \
    -D opengl=false -D gles1=disabled -D gles2=disabled -D llvm=enabled -D mesa-clc=enabled \
    -D precomp-compiler=enabled -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled
  meson compile -C build-tools mesa_clc vtn_bindgen2 panfrost_compile
  cp build-tools/src/compiler/clc/mesa_clc build-tools/src/compiler/spirv/vtn_bindgen2 \
    build-tools/src/panfrost/clc/panfrost_compile tools/
fi

# Debian's wayland-protocols is older than the 1.49 Mesa asks for; its wrap fetches the release
PATH="/work/tools:$PATH" meson setup "src/mesa-$ver" build --cross-file /recipe/armhf.ini \
  --prefix=/usr --libdir=lib32 --sysconfdir=/etc --buildtype=plain --optimization=2 --wrap-mode=default \
  -D b_ndebug=true -D b_pie=true \
  -D llvm=disabled -D mesa-clc=system -D precomp-compiler=system \
  -D gallium-drivers=panfrost -D vulkan-drivers= -D vulkan-layers= \
  -D platforms=x11,wayland -D glx=dri -D egl=enabled -D gbm=enabled -D glvnd=enabled -D gles2=enabled \
  -D gallium-va=disabled -D video-codecs= -D gallium-rusticl=false -D teflon=false \
  -D valgrind=disabled -D libunwind=disabled -D lmsensors=disabled -D android-libbacktrace=disabled \
  -D build-tests=false -D tools= -D html-docs=disabled
PATH="/work/tools:$PATH" meson compile -C build
meson install -C build --destdir /out/mesa --no-rebuild --strip
# The glvnd vendor files and drirc defaults are the aarch64 Mesa's, and name no architecture
rm -rf /out/mesa/usr/include /out/mesa/usr/lib32/pkgconfig /out/mesa/usr/share/glvnd /out/mesa/usr/share/drirc.d \
  /out/mesa/usr/share/pkgconfig /out/mesa/usr/share/wayland-protocols
find /out/mesa/usr/lib32 -maxdepth 1 -name '*.so' -type l -delete
find /out/mesa -type f -name '*.so*' -exec arm-linux-gnueabihf-readelf -h {} + | grep -c 'Machine:.*ARM'
