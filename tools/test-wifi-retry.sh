#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Tests duodeck-wifi-retry against a fake nmcli: it reconnects only an idle Wi-Fi device that may autoconnect and has a saved network.
# Adapted from MicroDeck's tests/test_wifi_retry.py (https://github.com/xXJSONDeruloXx/SteamOSXX, commit bd07dc7, by XxJSONDeruloxX).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
script=$here/../rootfs/overlay/usr/local/sbin/duodeck-wifi-retry
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/nmcli" <<'FAKE'
#!/bin/sh
echo "$*" >>"$LOG"
case "$*" in
  "radio wifi") echo "$RADIO" ;;
  "-t -f DEVICE,TYPE device") printf 'lo:loopback\nwlp1s0:wifi\n' ;;
  "-g GENERAL.STATE device show wlp1s0") echo "$STATE" ;;
  "-g GENERAL.AUTOCONNECT device show wlp1s0") echo "$AUTO" ;;
  "-g TYPE,AUTOCONNECT connection show") printf '%b' "$CONNS" ;;
  *) exit 0 ;;
esac
FAKE
chmod +x "$tmp/nmcli"
fail=0
# check EXPECT RADIO STATE AUTO CONNS: EXPECT is yes when "device connect wlp1s0" must be called
check() {
  expect=$1; shift
  : >"$tmp/log"
  DUODECK_NMCLI=$tmp/nmcli LOG=$tmp/log RADIO=$1 STATE=$2 AUTO=$3 CONNS=$4 sh "$script" >/dev/null
  if grep -q 'device connect wlp1s0' "$tmp/log"; then got=yes; else got=no; fi
  [ "$got" = "$expect" ] || { echo "FAIL: expected $expect, got $got ($*)"; fail=1; }
}
wl='802-11-wireless:yes\nloopback:no\n'
check yes enabled '30 (disconnected)' yes "$wl"
check no  enabled '100 (connected)' yes "$wl"
check no  enabled '50 (connecting (configuring))' yes "$wl"
check no  enabled '30 (disconnected)' no "$wl"
check no  disabled '30 (disconnected)' yes "$wl"
check no  enabled '30 (disconnected)' yes '802-3-ethernet:yes\n'
check no  enabled '30 (disconnected)' yes '802-11-wireless:no\n'
[ "$fail" = 0 ] && echo "wifi-retry: all checks passed"
exit "$fail"
