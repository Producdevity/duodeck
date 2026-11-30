FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates xz-utils meson ninja-build glslang-tools mingw-w64 g++-mingw-w64 python3 make coreutils file patch \
  && for a in i686 x86_64; do \
       update-alternatives --set $a-w64-mingw32-gcc /usr/bin/$a-w64-mingw32-gcc-posix \
       && update-alternatives --set $a-w64-mingw32-g++ /usr/bin/$a-w64-mingw32-g++-posix; done \
  && rm -rf /var/lib/apt/lists/*
