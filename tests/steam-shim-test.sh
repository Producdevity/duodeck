#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# steam-shims/taskset: the web helper starts without a core mask and with the extra arguments, whatever mask Steam's
# steamwebhelper.sh gives taskset; any other taskset call goes to the real one.
root=$(cd "$(dirname "$0")/.." && pwd)
shim=$root/rootfs/overlay/usr/lib/duodeck/steam-shims/taskset
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/steam"
printf '#!/bin/sh\necho "$@"\n' >"$tmp/steam/steamwebhelper"
chmod +x "$tmp/steam/steamwebhelper"
fail=0
want='-lang=en --enable-features=A --disable-hang-monitor --enable-features=A,AllowUndamagedNonrootRenderPassToSkip'
for mask in '0x7c' '0xfc' '-c 2-6' '-a 0x7c'; do
  # steam-effects is not there on the build host; the shim starts it in the background
  # shellcheck disable=SC2086
  got=$(XDG_RUNTIME_DIR=$tmp STEAM_UI_LIGHT_EFFECTS=0 bash "$shim" $mask "$tmp/steam/steamwebhelper" -lang=en \
    --enable-features=A 2>/dev/null)
  case $got in
    "$want --remote-debugging-pipe" | "$want") ;;
    *) echo "taskset $mask: got '$got'"; fail=1 ;;
  esac
done
if [ -x /usr/bin/taskset ]; then
  bash "$shim" -c 0 true || { echo "another command was not passed to taskset"; fail=1; }
fi
exit $fail
