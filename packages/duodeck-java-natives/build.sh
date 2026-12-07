#!/bin/sh
# Builds duodeck-java-natives for Arch Linux ARM in Docker on an arm64 host (tools/build-package.sh). Output: out/packages/.
exec "$(dirname "$0")/../../tools/build-package.sh" duodeck-java-natives
