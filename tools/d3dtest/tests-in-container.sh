#!/bin/bash
# Runs in duodeck-d3dtest-build: /tc/llvm-mingw.tar.xz, /src (tools/d3dtest, read-only), /out.
# Builds d3d9test.exe, d3d10test.exe and d3d11test.exe for x86_64 (out/x64), i686 (out/x32) and ARM64EC (out/arm64ec, best effort).
set -euo pipefail
mkdir -p /opt/tc && tar -C /opt/tc --strip-components=1 -xf /tc/llvm-mingw.tar.xz
export PATH=/opt/tc/bin:$PATH
build() {
  local arch=$1 d=$2
  mkdir -p "/out/$d"
  "$arch-w64-mingw32-clang++" -O2 -std=c++17 -static -Wall -o "/out/$d/d3d9test.exe" /src/d3d9test.cpp -I/src -ld3d9 -luser32 -lgdi32 -luuid
  "$arch-w64-mingw32-clang++" -O2 -std=c++17 -static -Wall -o "/out/$d/d3d11test.exe" /src/d3d11test.cpp -I/src -ld3d11 -ldxgi -luser32 -lgdi32 -ldxguid -luuid
  "$arch-w64-mingw32-clang++" -O2 -std=c++17 -static -Wall -o "/out/$d/d3d10test.exe" /src/d3d10test.cpp -I/src -ld3d10 -ldxgi -luser32 -lgdi32 -ldxguid -luuid
  llvm-strip "/out/$d"/*.exe
}
build x86_64 x64
build i686 x32
build arm64ec arm64ec || echo "ARM64EC test build failed; x64 and x32 are complete"
