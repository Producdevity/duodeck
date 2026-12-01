#!/bin/bash
# Builds DXVK-Sarek (from source; mingw-w64 gcc for x86_64 and i686, llvm-mingw for ARM64EC) and the d3d9test, d3d10test and
# d3d11test programs (llvm-mingw), for x86_64, i686 and ARM64EC.
# Needs Docker. Output: out/d3dtest/{sarek,bin}/<x64|x32|arm64ec>/ and out/d3dtest/d3dtest.tar.gz.
# Measurements: docs/panvk-dxvk.md, "Measured on the RG DS".
set -euo pipefail
cd "$(dirname "$0")/.."

LLVM_MINGW=20261117
LLVM_MINGW_FILE=llvm-mingw-$LLVM_MINGW-ucrt-ubuntu-22.04-aarch64.tar.xz
# Published as the release asset digest on github.com/mstorsjo/llvm-mingw
LLVM_MINGW_SHA256=6d9442ead9ace3b3e4c3389bfef69f93f873305e0705e6cc60978ac895320872
SAREK_TAG=v1.14.1
SAREK_COMMIT=0c0e8f6f62c7cb37dbf5d38413517efa00c08fef

tc=cache/llvm-mingw/$LLVM_MINGW_FILE
if [ ! -f "$tc" ]; then
  mkdir -p cache/llvm-mingw
  curl -fSL -o "$tc.part" "https://github.com/mstorsjo/llvm-mingw/releases/download/$LLVM_MINGW/$LLVM_MINGW_FILE"
  mv "$tc.part" "$tc"
fi
echo "$LLVM_MINGW_SHA256  $tc" | shasum -a 256 -c -

if [ ! -d cache/dxvk-sarek/src ]; then
  mkdir -p cache/dxvk-sarek
  git clone --depth 1 --branch "$SAREK_TAG" --recurse-submodules --shallow-submodules \
    https://github.com/pythonlover02/DXVK-Sarek cache/dxvk-sarek/src
fi
[ "$(git -C cache/dxvk-sarek/src rev-parse HEAD)" = "$SAREK_COMMIT" ] || { echo "cache/dxvk-sarek/src is not $SAREK_TAG"; exit 1; }

docker build -q --platform linux/arm64 -t duodeck-d3dtest-build tools/d3dtest >/dev/null
rm -rf out/d3dtest/sarek out/d3dtest/bin
mkdir -p out/d3dtest/sarek out/d3dtest/bin
docker run --rm --platform linux/arm64 -v "$PWD/$tc:/tc/llvm-mingw.tar.xz:ro" \
  -v "$PWD/cache/dxvk-sarek/src:/sarek:ro" -v "$PWD/tools/d3dtest:/cross:ro" -v "$PWD/out/d3dtest/sarek:/out" \
  duodeck-d3dtest-build bash /cross/sarek-in-container.sh
docker run --rm --platform linux/arm64 -v "$PWD/$tc:/tc/llvm-mingw.tar.xz:ro" \
  -v "$PWD/tools/d3dtest:/src:ro" -v "$PWD/out/d3dtest/bin:/out" \
  duodeck-d3dtest-build bash /src/tests-in-container.sh

cp cache/dxvk-sarek/src/LICENSE out/d3dtest/sarek/LICENSE
cp tools/d3dtest/bmpdiff.py out/d3dtest/bmpdiff.py
tar -C out -czf out/d3dtest/d3dtest.tar.gz d3dtest/sarek d3dtest/bin d3dtest/bmpdiff.py
(cd out/d3dtest && find sarek bin -type f \( -name '*.dll' -o -name '*.exe' \) | sort | xargs shasum -a 256)
ls -l out/d3dtest/d3dtest.tar.gz
