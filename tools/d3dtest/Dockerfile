FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates xz-utils meson ninja-build glslang-tools python3 make coreutils file patch \
  && rm -rf /var/lib/apt/lists/*
