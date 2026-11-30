#!/bin/bash
# Runs in duodeck-d3dtest-build: /tc/llvm-mingw.tar.xz, /sarek (source, read-only), /out.
# Builds DXVK-Sarek for x86_64, i686 and ARM64EC with llvm-mingw, with /cross/sarek-patches applied. ARM64EC is best
# effort: a failure there is reported, not fatal.
set -euo pipefail
cp -a /sarek /build-src
for p in /cross/sarek-patches/*.patch; do [ -e "$p" ] && patch -d /build-src -Np1 -i "$p"; done
mkdir -p /opt/tc && tar -C /opt/tc --strip-components=1 -xf /tc/llvm-mingw.tar.xz
export PATH=/opt/tc/bin:$PATH
build() {
  local arch=$1 d=$2
  meson setup "/build/$arch" /build-src --cross-file "/cross/cross-$arch.txt" \
    --buildtype release -Dstrip=true -Denable_d3d8=false -Denable_ddraw=false -Denable_d3d10=false
  ninja -C "/build/$arch"
  mkdir -p "/out/$d"
  cp "/build/$arch"/src/dxgi/dxgi.dll "/build/$arch"/src/d3d9/d3d9.dll "/build/$arch"/src/d3d11/d3d11.dll "/out/$d/"
}
build x86_64 x64
build i686 x32
build arm64ec arm64ec || echo "ARM64EC build failed; x64 and x32 are complete"
