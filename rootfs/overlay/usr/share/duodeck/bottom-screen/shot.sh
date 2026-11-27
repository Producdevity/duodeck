#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Asks gamescope for a screenshot of the main screen and copies it to ~/Pictures. Prints the file name.
# The request is the same X property the rest of DuoDeck's screenshot tooling uses; gamescope writes /tmp/gamescope.png
# and deletes the property when it is done.
src=/tmp/gamescope.png
dir=${XDG_PICTURES_DIR:-$HOME/Pictures}
mkdir -p "$dir" || exit 1
mark=$(mktemp) || exit 1
trap 'rm -f "$mark"' EXIT
xprop -root -f GAMESCOPECTRL_DEBUG_REQUEST_SCREENSHOT 32c -set GAMESCOPECTRL_DEBUG_REQUEST_SCREENSHOT 3 || exit 1
for _ in $(seq 40); do
  sleep 0.25
  [ "$src" -nt "$mark" ] && [ -s "$src" ] && break
done
[ "$src" -nt "$mark" ] || exit 1
sleep 0.3
name=duodeck-$(date +%Y%m%d-%H%M%S).png
cp "$src" "$dir/$name" || exit 1
echo "$name"
