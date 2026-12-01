#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs every tests/*-test.sh and tests/*-test.py on the build host, with no device, network or container. A test exits 0
# when it passes. Test layout after armada-os/armada's Justfile `test` recipe (GPL-2.0-or-later). tools/test-emulators.sh
# needs a container and network and is run separately.
here=$(cd "$(dirname "$0")" && pwd)
failed=0 total=0
for t in "$here"/*-test.sh "$here"/*-test.py; do
  [ -e "$t" ] || continue
  total=$((total + 1))
  case $t in
    *.py) cmd="python3 -I $t" ;;
    *) cmd="sh $t" ;;
  esac
  if $cmd >/tmp/duodeck-test.$$ 2>&1; then
    echo "pass  $(basename "$t")"
  else
    echo "FAIL  $(basename "$t")"
    sed 's/^/      /' /tmp/duodeck-test.$$
    failed=$((failed + 1))
  fi
done
rm -f /tmp/duodeck-test.$$
echo "$((total - failed)) of $total test files passed"
[ "$failed" = 0 ]
