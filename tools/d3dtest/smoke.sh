#!/bin/bash
# Optional host check of the built binaries: runs the x64 tests under Wine 9 (amd64 container, Xvfb) with WineD3D
# on Mesa llvmpipe, then with the Sarek DLLs on lavapipe, and compares the readbacks. Needs tools/build-d3dtests.sh first.
set -euo pipefail
cd "$(dirname "$0")/../.."
docker build -q --platform linux/amd64 -f tools/d3dtest/Dockerfile.wine -t duodeck-d3dtest-wine tools/d3dtest >/dev/null
rm -rf out/d3dtest/smoke && mkdir -p out/d3dtest/smoke
docker run --rm --platform linux/amd64 -v "$PWD/out/d3dtest:/o" duodeck-d3dtest-wine bash -c '
  export WINEPREFIX=/tmp/pfx WINEARCH=win64 WINEDEBUG=-all PATH=/usr/lib/wine:$PATH
  wine64 wineboot -i >/dev/null 2>&1; wineserver -w
  run() { # dir overrides exe label
    (cd "$1" && WINEDLLOVERRIDES="$2" xvfb-run -a -s "-screen 0 1024x768x24" wine64 "$3" 6 "Z:\\o\\smoke\\$4" >/dev/null 2>&1)
    grep RESULT "/o/smoke/$4.log"
  }
  cp /o/sarek/x64/*.dll /o/bin/x64/*.exe /tmp/ 2>/dev/null
  for api in d3d9 d3d11; do
    run /o/bin/x64 "" ${api}test.exe wined3d-$api
    run /tmp "d3d9,d3d11,dxgi=n" ${api}test.exe sarek-$api
  done'
for api in d3d9 d3d11; do
  python3 out/d3dtest/bmpdiff.py out/d3dtest/smoke/wined3d-$api.bmp out/d3dtest/smoke/sarek-$api.bmp
done
