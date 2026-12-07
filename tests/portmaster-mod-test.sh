#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# mod_DuoDeck.txt's get_controls keeps SDL_GAMECONTROLLERCONFIG under Linux's 128 KiB limit on one environment string
# and hands SDL the full database through SDL_GAMECONTROLLERCONFIG_FILE.
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp" /tmp/gamecontrollerdb.txt' EXIT
mkdir "$tmp/pm"
i=0
while [ $i -lt 6000 ]; do
  printf '%032d,Pad %d,a:b0,b:b1,platform:Linux,\n' "$i" "$i"
  i=$((i + 1))
done >"$tmp/pm/gamecontrollerdb.txt"
[ "$(wc -c <"$tmp/pm/gamecontrollerdb.txt")" -gt 262144 ] || { echo "test database too small"; exit 1; }
HOME=$tmp bash -c '
  controlfolder=$1
  source "$2"
  get_controls
  [ "${#sdl_controllerconfig}" -lt 131072 ] || { echo "environment string of ${#sdl_controllerconfig} bytes"; exit 1; }
  cmp -s "$SDL_GAMECONTROLLERCONFIG_FILE" "$controlfolder/gamecontrollerdb.txt" || { echo "SDL file is not the full database"; exit 1; }
  [ "$ANALOGSTICKS" = 2 ] || { echo "ANALOGSTICKS=$ANALOGSTICKS"; exit 1; }
' _ "$tmp/pm" "$root/rootfs/overlay/usr/lib/duodeck/portmaster/mod_DuoDeck.txt"
