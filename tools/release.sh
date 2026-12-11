#!/bin/bash
# Builds a release from a commit into out/release/<version>/: the image without SSH keys (.img.xz), SHA256SUMS,
# the list of Arch packages in it, and the source bundle (tools/release-sources.sh). Publishing is a separate,
# manual step (docs/release.md).
#   tools/release.sh [--no-sources] [--rebuild] <version> [commit]      e.g. tools/release.sh 0.1.0-alpha.1
# The build runs in a git worktree of the commit, so uncommitted work never reaches a release. The kernel, our
# packages, the FEX root and DXVK-Sarek are reused from out/ when their sources in the working tree are the same as in
# the commit, with nothing uncommitted or untracked; otherwise, or with --rebuild, they are built in the worktree.
# A reused build is trusted to come from those sources: nothing records what an out/ file was built from.
set -euo pipefail
cd "$(dirname "$0")/.."
sources=1 rebuild=0
while [ "${1:-}" = --no-sources ] || [ "${1:-}" = --rebuild ]; do
  [ "$1" = --no-sources ] && sources=0 || rebuild=1
  shift
done
version=${1:?usage: tools/release.sh [--no-sources] [--rebuild] <version> [commit]}
commit=$(git rev-parse --verify "${2:-HEAD}^{commit}")
DEVICE_NAME=${DEVICE_NAME:-anbernic-rg-ds}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]] || { echo "version must look like 0.1.0-alpha.1"; exit 1; }

# Old paged-out swap is not pressure: memory_pressure's free percentage is what decides
free_pct=$(memory_pressure -Q 2>/dev/null | sed -n 's/.*free percentage: \([0-9]*\)%.*/\1/p')
[ "${free_pct:-100}" -ge 15 ] || { echo "only ${free_pct}% of memory is free; builds wait until 15% is"; exit 1; }
free_gb=$(df -g . | awk 'NR == 2 { print $4 }')
[ "$free_gb" -ge 15 ] || { echo "only $free_gb GB of disk is free; builds need 15 GB"; exit 1; }

rel=$PWD/out/release/$version
wt=$rel/src
mkdir -p "$rel"
git worktree remove --force "$wt" 2>/dev/null || rm -rf "$wt"
git worktree add -q --detach "$wt" "$commit"
# a clone, not a link: the build containers mount only the worktree
cp -cR cache "$wt/cache"
mkdir -p "$wt/out/packages" "$wt/out/$DEVICE_NAME" "$wt/out/d3dtest"
echo "== $version from $(git log -1 --format='%h %s' "$commit")"

reuse() {
  local artefact=$1 build=$2; shift 2
  local changed
  changed=$( { git diff --name-only "$commit" -- "$@"; git ls-files --others --exclude-standard -- "$@"; } | head -3)
  if [ "$rebuild" = 0 ] && [ -z "$changed" ] && [ -e "out/$artefact" ]; then
    echo "reuse out/$artefact (built $(stat -f %Sm "out/$artefact"))"
    mkdir -p "$(dirname "$wt/out/$artefact")"
    cp -cR "out/$artefact" "$wt/out/$artefact"
  else
    echo "build out/$artefact${changed:+ (changed: $(echo $changed))}"
    (cd "$wt" && $build)
  fi
}
reuse "$DEVICE_NAME/kernel" "tools/build-kernel.sh $DEVICE_NAME" tools/build-kernel.sh kernel "devices/$DEVICE_NAME"
reuse fex-rootfs tools/build-fex-rootfs.sh tools/build-fex-rootfs.sh fex-rootfs packages/fex-mesa packages/mesa
reuse d3dtest/sarek tools/build-d3dtests.sh tools/build-d3dtests.sh tools/d3dtest
# the package loop in build-rootfs.sh may span several lines
names=$(awk '/^for name in/ {f = 1} f {s = s " " $0} f && /; do$/ {exit}
  END {gsub(/\\/, "", s); sub(/^ *for name in /, "", s); sub(/; do$/, "", s); gsub(/ +/, " ", s); print s}' "$wt/tools/build-rootfs.sh")
[ -n "$names" ] || { echo "no package list in tools/build-rootfs.sh"; exit 1; }
for name in $names; do
  recipe=$wt/packages/$name/PKGBUILD
  epoch=$(sed -n 's/^epoch=//p' "$recipe")
  file=$name-${epoch:+$epoch:}$(sed -n 's/^pkgver=//p' "$recipe")-$(sed -n 's/^pkgrel=//p' "$recipe")-aarch64.pkg.tar.xz
  reuse "packages/$file" "packages/$name/build.sh" "packages/$name"
  case $name in mesa) second=vulkan-panfrost ;; wireplumber) second=libwireplumber ;; *) second= ;; esac
  second=${second:+$second-${file#"$name"-}}
  if [ -n "$second" ] && [ ! -e "$wt/out/packages/$second" ]; then cp -c "out/packages/$second" "$wt/out/packages/"; fi
done

echo "== image"
(cd "$wt" && tools/fetch.sh "$DEVICE_NAME" && tools/build-rootfs.sh &&
  SSH_KEY= DUODECK_VERSION=$version tools/build-image.sh "$DEVICE_NAME")
name=duodeck-$version-$DEVICE_NAME
mv "$wt/out/$DEVICE_NAME/duodeck-$DEVICE_NAME.img" "$rel/$name.img"
tools/verify-image.sh "$rel/$name.img" "$version"

echo "== compress"
rm -f "$rel/$name.img.xz"
xz -T0 --memlimit-compress=2GiB -9 -k "$rel/$name.img"
git -C "$wt" log -1 --format='%H' > "$rel/COMMIT"

if [ "$sources" = 1 ]; then
  echo "== sources"
  cid=$(docker create --platform linux/arm64 duodeck-rootfs /bin/true)
  docker cp "$cid:/usr/share/duodeck/duodeck-screenshot.debian.tsv" "$wt/out/" && docker rm "$cid" >/dev/null
  tools/release-sources.sh --fex-packages "$wt/out/fex-rootfs/fex-mesa.packages.txt" \
    --debian-versions "$wt/out/duodeck-screenshot.debian.tsv" --busybox-versions "$wt/out/$DEVICE_NAME/busybox.debian.tsv" "$version" "$commit" "$rel/$name.packages.txt" "$rel"
fi
(cd "$rel" && find . -maxdepth 1 -type f ! -name COMMIT ! -name 'SHA256SUMS*' ! -name '.*' | sed 's|^\./||' | sort >.files &&
  xargs shasum -a 256 <.files >SHA256SUMS && rm .files && cat SHA256SUMS)
# GitHub refuses release assets of 2 GiB or more
too_big=$(find "$rel" -maxdepth 1 -type f ! -name '*.img' ! -name COMMIT -size +2097151k)
[ -z "$too_big" ] || { echo "too big for a GitHub release asset: $too_big"; exit 1; }
ls -l "$rel"
