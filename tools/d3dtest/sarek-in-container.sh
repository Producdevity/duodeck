#!/bin/bash
# Runs in duodeck-d3dtest-build: /tc/llvm-mingw.tar.xz, /sarek (source, read-only), /out.
# Builds DXVK-Sarek with /cross/sarek-patches applied: x86_64 and i686 with mingw-w64 gcc (posix threads), ARM64EC with
# llvm-mingw. The llvm-mingw i686 build crashes under FEX at its first log line. ARM64EC is best effort: a failure there
# is reported, not fatal.
set -euo pipefail
cp -a /sarek /build-src
for p in /cross/sarek-patches/*.patch; do [ -e "$p" ] && patch -d /build-src -Np1 -i "$p"; done
build() {
  local arch=$1 d=$2 cross=$3
  meson setup "/build/$arch" /build-src --cross-file "$cross" \
    --buildtype release -Dstrip=true -Denable_ddraw=false
  # one job per core ran an 8 GB Docker VM out of memory in the gcc builds
  ninja -C "/build/$arch" -j "${JOBS:-6}"
  mkdir -p "/out/$d"
  cp "/build/$arch"/src/{dxgi/dxgi,d3d8/d3d8,d3d9/d3d9,d3d10/d3d10core,d3d11/d3d11}.dll "/out/$d/"
}
build x86_64 x64 /build-src/build-win64.txt
build i686 x32 /build-src/build-win32.txt
# llvm-mingw also installs <triple>-gcc names, so it goes on PATH only after the gcc builds.
mkdir -p /opt/tc && tar -C /opt/tc --strip-components=1 -xf /tc/llvm-mingw.tar.xz
export PATH=/opt/tc/bin:$PATH
build arm64ec arm64ec /cross/cross-arm64ec.txt || echo "ARM64EC build failed; x64 and x32 are complete"
