#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# DuoDeck's Proton: Valve's Proton for ARM64 at the commit below with patches/proton and patches/wine, and
# DXVK-Sarek's d3d11, d3d10core and dxgi in its DXVK folder, packed for Arch Linux ARM (PKGBUILD). Needs Docker and
# about 32 GB free. On macOS the Proton build runs in an arm64 Linux container (JOBS sets make's parallelism, default 6).
#   build.sh          tarball (needs tools/build-d3dtests.sh first), then package: out/duodeck-proton/, out/packages/
#   build.sh tarball  out/duodeck-proton/duodeck-proton-<tag>.tar.xz only
#   build.sh package  out/packages/ from an existing tarball
#   build.sh check    apply the patches only
#   build.sh parts    build only wineserver, win32u.so and opengl32.so, stripped like the full build: out/duodeck-proton/parts/
#   build.sh repack   tarball from the existing one with those parts swapped in (needs build.sh parts first), then package.
#                     Only for a change that leaves the rest of the tarball as a full build would make it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
PROTON_TAG=proton-11.0-3
PROTON_COMMIT=e78e12322b45bb31e95420a98d41e9aa13c2c07f
WINE_COMMIT=957ac7cfa4f533fe995b3cccdddf9646b25f16f0
name=duodeck-proton-${PROTON_TAG#proton-}
src=$root/cache/duodeck-proton/src
build=$root/cache/duodeck-proton/build
out=$root/out/duodeck-proton

package() {
  [ -f "$out/$name.tar.xz" ] || { echo "run packages/duodeck-proton/build.sh tarball first"; exit 1; }
  grep -qx "_tag=${PROTON_TAG#proton-}" "$here/PKGBUILD" && grep -qx "pkgver=$(echo "${PROTON_TAG#proton-}" | tr - .)" "$here/PKGBUILD" ||
    { echo "PKGBUILD's _tag and pkgver are not ${PROTON_TAG#proton-}"; exit 1; }
  SOURCES_DIR=$out "$root/tools/build-package.sh" duodeck-proton
  ls -l "$root"/out/packages/duodeck-proton-*
}
mode=${1:-all}
if [ "$mode" = package ]; then
  package
  exit 0
fi
if [ "$mode" = repack ]; then
  [ -f "$out/$name.tar.xz" ] || { echo "no $name.tar.xz to repack: run build.sh tarball first"; exit 1; }
  for f in wineserver win32u.so opengl32.so; do [ -f "$out/parts/$f" ] || { echo "run build.sh parts first"; exit 1; }; done
  # copy the old entries, with the parts' contents in place of wineserver, win32u.so and opengl32.so
  python3 -I - "$out/$name.tar.xz" "$out/$name.tar.xz.new" "$out/parts" "$name" <<'PY'
import sys, tarfile
old, new, parts, name = sys.argv[1:]
swap = {f"{name}/files/bin-arm64/wineserver": "wineserver",
        f"{name}/files/lib/wine/aarch64-unix/win32u.so": "win32u.so",
        f"{name}/files/lib/wine/aarch64-unix/opengl32.so": "opengl32.so"}
done = set()
with tarfile.open(old, "r|xz") as src, tarfile.open(new, "w:xz", format=tarfile.PAX_FORMAT) as dst:
    for m in src:
        if m.name in swap:
            with open(f"{parts}/{swap[m.name]}", "rb") as f:
                m.size = f.seek(0, 2); f.seek(0)
                dst.addfile(m, f)
            done.add(m.name)
        else:
            dst.addfile(m, src.extractfile(m) if m.isreg() else None)
assert done == set(swap), sorted(set(swap) - done)
PY
  mv "$out/$name.tar.xz.new" "$out/$name.tar.xz"
  ls -l "$out/$name.tar.xz"
  package
  exit 0
fi
if [ "$(uname -s)" != Linux ] && [ "$mode" != check ] && [ "$mode" != parts ]; then
  # Proton's makefile passes its paths to docker run, so they must mean the same in the Docker VM
  docker build -q --platform linux/arm64 -t duodeck-proton-runner - >/dev/null <<'EOF'
FROM docker:cli
RUN apk add --no-cache bash make git tar xz coreutils
EOF
  docker run --rm --platform linux/arm64 -v /var/run/docker.sock:/var/run/docker.sock -v "$root:$root" \
    -w "$root" -e JOBS="${JOBS:-6}" \
    -e CARGO_HOME="$root/cache/duodeck-proton/cargo" duodeck-proton-runner bash "$here/build.sh" tarball
  [ "$mode" = all ] && package
  exit 0
fi

if [ ! -d "$src/.git" ]; then
  mkdir -p "${src%/*}"
  git clone --branch "$PROTON_TAG" https://github.com/ValveSoftware/Proton "$src"
fi
[ "$(git -C "$src" rev-parse HEAD)" = "$PROTON_COMMIT" ] || { echo "$src is not $PROTON_TAG"; exit 1; }
if [ "$mode" = check ] || [ "$mode" = parts ]; then
  git -C "$src" submodule update --init --depth 1 wine
else
  git -C "$src" submodule update --init --recursive --depth 1
  # the makefile runs git describe in FEX
  git -C "$src/FEX" describe >/dev/null 2>&1 || git -C "$src/FEX" fetch -q --unshallow origin 'refs/tags/*:refs/tags/*'
fi
[ "$(git -C "$src/wine" rev-parse HEAD)" = "$WINE_COMMIT" ] || { echo "$src/wine is not $WINE_COMMIT"; exit 1; }
git -C "$src" checkout -- proton
git -C "$src/wine" checkout -- .
git -C "$src" apply "$here"/patches/proton/*.patch
git -C "$src/wine" apply "$here"/patches/wine/*.patch
[ "$mode" = check ] && { echo "patches apply to $PROTON_TAG"; exit 0; }

if [ "$mode" = parts ]; then
  # Valve's SDK image and aarch64 flags for Proton 11.0 (Makefile.in, make/rules-*.mk)
  sdk=registry.gitlab.steamos.cloud/proton/steamrt4/sdk/arm64-llvm:4.0.20260714.251823-0
  mkdir -p "$out/parts" "$root/cache/duodeck-proton/wine-obj"
  docker run --rm --platform linux/arm64 -v "$src/wine:/src:ro" -v "$root/cache/duodeck-proton/wine-obj:/obj" \
    -v "$out/parts:/out" -e JOBS "$sdk" bash -euo pipefail -c '
    rm -rf /tmp/wine && cp -a /src /tmp/wine && cd /tmp/wine
    tools/make_requests
    XDG_CACHE_HOME=/obj dlls/winevulkan/make_vulkan -x vk.xml -X video.xml
    tools/make_specfiles || true
    autoreconf -fi >/obj/autoreconf.log 2>&1
    cd /obj
    [ -f Makefile ] || CFLAGS="-O2 -fwrapv -fno-strict-aliasing -ggdb -ffunction-sections -fdata-sections -fno-omit-frame-pointer -march=armv8.2-a -mtune=cortex-x3" \
      /tmp/wine/configure -C --disable-tests --with-mingw --enable-archs=arm64ec,aarch64,i386,x86_64 \
        --host=aarch64-linux-gnu >/obj/configure.log
    make -j"${JOBS:-$(nproc)}" server/wineserver dlls/win32u/win32u.so dlls/opengl32/opengl32.so >/obj/make.log
    # as Proton'"'"'s makefile strips them (rules-common.mk install-strip, Makefile.in)
    llvm-objcopy --strip-debug server/wineserver /out/wineserver
    for f in win32u opengl32; do
      llvm-objcopy --strip-debug --set-section-flags .text=contents,alloc,load,readonly,code dlls/$f/$f.so /out/$f.so
    done'
  ls -l "$out/parts"
  exit 0
fi

for a in arm64ec x32 x64; do
  [ -f "$root/out/d3dtest/sarek/$a/dxgi.dll" ] || { echo "run tools/build-d3dtests.sh first"; exit 1; }
done
mkdir -p "$build" "$out"
(cd "$build" && "$src/configure.sh" --target-arch=arm64 --container-engine=docker --build-name="$name" &&
  make -j"${JOBS:-$(nproc)}" redist)
dist=$build/redist
declare -A arch=([arm64ec]=aarch64-windows [x32]=i386-windows [x64]=x86_64-windows)
for a in "${!arch[@]}"; do
  d=$dist/files/lib/wine/dxvk/${arch[$a]}
  [ -d "$d" ] || continue
  for f in d3d11 d3d10core dxgi; do
    [ -f "$root/out/d3dtest/sarek/$a/$f.dll" ] && cp "$root/out/d3dtest/sarek/$a/$f.dll" "$d/$f.dll"
  done
done
tar -C "$build" -cJf "$out/$name.tar.xz" --transform "s,^redist,$name," redist
ls -l "$out/$name.tar.xz"
[ "$mode" = all ] && package
exit 0
