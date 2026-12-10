#!/bin/bash
# Builds FEX's Windows parts for Proton on ARM64 (libarm64ecfex for x86-64 code, libwow64fex for 32-bit x86 code, and
# their Unix libraries) from an upstream FEX release, as a DuoDeck component: out/components/fex-<version>.tar.xz.
# Same CMake options as FEX's own Wine DLL build (.github/workflows/wine_build). Needs Docker on an arm64 host.
#   components/fex/build.sh [TAG COMMIT]
#   components/fex/build.sh --duodeck    the release of packages/duodeck-fex-emu with its patches:
#                                        out/components/fex-duodeck-<version>.tar.xz
set -euo pipefail
cd "$(dirname "$0")/../.."
recipe=packages/duodeck-fex-emu
id=fex title=FEX
[ "${1:-}" = --duodeck ] && { id=fex-duodeck title="FEX (DuoDeck)"; shift; }
TAG=${1:-FEX-$(sed -n 's/^pkgver=//p' $recipe/PKGBUILD)}
COMMIT=${2:-$(sed -n 's/^_commit=//p' $recipe/PKGBUILD)}
# Same toolchain as tools/build-d3dtests.sh
LLVM_MINGW=20261117
LLVM_MINGW_FILE=llvm-mingw-$LLVM_MINGW-ucrt-ubuntu-22.04-aarch64.tar.xz
LLVM_MINGW_SHA256=6d9442ead9ace3b3e4c3389bfef69f93f873305e0705e6cc60978ac895320872

tc=cache/llvm-mingw/$LLVM_MINGW_FILE
if [ ! -f "$tc" ]; then
  mkdir -p cache/llvm-mingw
  curl -fSL -o "$tc.part" "https://github.com/mstorsjo/llvm-mingw/releases/download/$LLVM_MINGW/$LLVM_MINGW_FILE"
  mv "$tc.part" "$tc"
fi
echo "$LLVM_MINGW_SHA256  $tc" | shasum -a 256 -c -

src=cache/fex/$TAG
if [ ! -d "$src" ]; then
  mkdir -p cache/fex
  git clone --depth 1 --branch "$TAG" https://github.com/FEX-Emu/FEX "$src.part"
  git -C "$src.part" submodule update --init --depth 1
  mv "$src.part" "$src"
fi
[ "$(git -C "$src" rev-parse HEAD)" = "$COMMIT" ] || { echo "$src is not $TAG ($COMMIT)"; exit 1; }

version=${TAG#FEX-}
patches=$(mktemp -d)
trap 'rm -rf "$patches"' EXIT
if [ $id = fex-duodeck ]; then
  version=$version-$(sed -n 's/^pkgrel=//p' $recipe/PKGBUILD)
  cp $recipe/*.patch "$patches/"
fi
docker build -q --platform linux/arm64 -t duodeck-fex-build components/fex >/dev/null
rm -rf "out/components/$id-$version"
mkdir -p out/components
docker run --rm --platform linux/arm64 -v "$PWD/$tc:/tc/llvm-mingw.tar.xz:ro" -v "$PWD/$src:/src:ro" \
  -v "$patches:/patches:ro" -v "$PWD/out/components:/out" -e ID=$id -e TITLE="$title" -e VERSION="$version" \
  -e COMMIT="$COMMIT" duodeck-fex-build bash -euo pipefail -c '
  mkdir -p /opt/tc && tar -C /opt/tc --strip-components=1 -xf /tc/llvm-mingw.tar.xz
  export PATH=/opt/tc/bin:$PATH
  cp -a /src /fex
  cd /fex
  for p in /patches/*.patch; do [ ! -e "$p" ] || patch -Np1 -i "$p"; done
  for target in wow64 arm64ec; do
    case $target in wow64) cc=aarch64 ;; arm64ec) cc=arm64ec ;; esac
    cmake -S . -B build_$target -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE=Data/CMake/toolchain_mingw.cmake \
      -DMINGW_TRIPLE=$cc-w64-mingw32 -DCMAKE_INSTALL_LIBDIR=/usr/lib/wine/aarch64-windows -G Ninja \
      -DENABLE_LTO=False -DENABLE_ASSERTIONS=False -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
      -DBUILD_TESTING=False -DCMAKE_INSTALL_PREFIX=/usr -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF
    cmake --build build_$target
    DESTDIR=/fex/install cmake --build build_$target -t install
  done
  # The Unix side is two tiny libraries Wine loads beside the DLLs; built with the system compiler
  CC=clang CXX=clang++ cmake -S Source/Windows/UnixLib -B build_unixlib -DCMAKE_BUILD_TYPE=Release -G Ninja \
    -DCMAKE_INSTALL_LIBDIR=/usr/lib/wine/aarch64-unix -DCMAKE_INSTALL_PREFIX=/usr
  cmake --build build_unixlib
  DESTDIR=/fex/install cmake --build build_unixlib -t install
  out=/out/$ID-$VERSION
  mkdir -p $out/aarch64-windows $out/aarch64-unix
  cp install/usr/lib/wine/aarch64-windows/libarm64ecfex.dll install/usr/lib/wine/aarch64-windows/libwow64fex.dll $out/aarch64-windows/
  cp install/usr/lib/wine/aarch64-unix/libarm64ecfex.so install/usr/lib/wine/aarch64-unix/libwow64fex.so $out/aarch64-unix/
  strip $out/aarch64-unix/*.so && chmod 755 $out/aarch64-unix/*.so
  cp LICENSE $out/LICENSE
  printf "{\"kind\": \"fex\", \"version\": \"%s-%s\", \"name\": \"%s %s\", \"source\": \"%s\", \"channel\": \"stable\", \"upstream_version\": \"%s\", \"build\": \"%s\"}\n" \
    "$ID" "$VERSION" "$TITLE" "$VERSION" "$ID" "$VERSION" "$COMMIT" > $out/duodeck-component.json
  file $out/*/*
'
COPYFILE_DISABLE=1 tar --no-xattrs -C out/components -cJf "out/components/$id-$version.tar.xz" "$id-$version"
rm -rf "out/components/$id-$version"
shasum -a 256 "out/components/$id-$version.tar.xz"
