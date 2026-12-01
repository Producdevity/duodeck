#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Every script in the image overlay parses with the interpreter its first line names, and every systemd unit has the
# section a unit needs. Catches the typo that would otherwise only show when the service starts on a device.
root=$(cd "$(dirname "$0")/.." && pwd)
fail=0
for f in $(find "$root/rootfs/overlay" "$root/tools" -type f ! -name '*.md' | sort); do
  line=$(head -c 200 "$f" | head -n 1)
  case $line in
    '#!/bin/sh'* | '#!/usr/bin/sh'*) sh -n "$f" || fail=1 ;;
    '#!/bin/bash'* | '#!/usr/bin/bash'* | '#!/usr/bin/env bash'*) bash -n "$f" || fail=1 ;;
    '#!/usr/bin/python3'* | '#!/usr/bin/env python3'*)
      python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$f" || fail=1 ;;
  esac
done
for f in "$root"/rootfs/overlay/etc/systemd/system/*.service "$root"/rootfs/overlay/etc/systemd/system/*.timer; do
  case $f in
    *.service) grep -q '^\[Service\]' "$f" || { echo "$f: no [Service]"; fail=1; } ;;
    *.timer) grep -q '^\[Timer\]' "$f" || { echo "$f: no [Timer]"; fail=1; } ;;
  esac
  grep -q '^\[Unit\]' "$f" || { echo "$f: no [Unit]"; fail=1; }
done
exit $fail
