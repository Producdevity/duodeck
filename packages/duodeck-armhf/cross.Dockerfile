# Cross toolchain for the armhf Mesa (packages/duodeck-armhf/build.sh): an arm64 Debian with the 32-bit ARM compiler,
# the armhf development files Mesa links against, and LLVM for Mesa's own build-time shader compilers. Nothing from this
# image is shipped; the libraries on the device are Arch Linux ARM's armv7h packages.
FROM debian:trixie
RUN dpkg --add-architecture armhf && apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl xz-utils patch file \
      crossbuild-essential-armhf build-essential meson ninja-build pkgconf python3 python3-mako python3-yaml \
      python3-packaging python3-ply python3-pycparser python3-setuptools bison flex glslang-tools \
      llvm-19-dev libclang-19-dev libclc-19-dev libllvmspirvlib-19-dev spirv-tools libzstd-dev zlib1g-dev \
      libexpat1-dev libdrm-dev wayland-protocols libwayland-bin libwayland-dev x11proto-dev \
      libdrm-dev:armhf libwayland-dev:armhf libwayland-egl-backend-dev:armhf libx11-dev:armhf libxext-dev:armhf libxcb1-dev:armhf \
      libxcb-dri2-0-dev:armhf libxcb-dri3-dev:armhf libxcb-present-dev:armhf libxcb-sync-dev:armhf \
      libxcb-xfixes0-dev:armhf libxcb-randr0-dev:armhf libxcb-glx0-dev:armhf libxcb-shm0-dev:armhf \
      libx11-xcb-dev:armhf libxshmfence-dev:armhf libxxf86vm-dev:armhf libxrandr-dev:armhf libxfixes-dev:armhf \
      zlib1g-dev:armhf libzstd-dev:armhf libexpat1-dev:armhf libglvnd-dev:armhf \
 && rm -rf /var/lib/apt/lists/*
# Mesa 26.3 builds wayland-protocols 1.49, whose XML needs a wayland-scanner newer than Debian's
RUN curl -fL -o /tmp/wayland.tar.xz https://gitlab.freedesktop.org/wayland/wayland/-/releases/1.26.0/downloads/wayland-1.26.0.tar.xz \
 && echo '64176eaa46e4969903e286f8e5ef8331affc17fdf03ac9b58381d2b23162b7a3  /tmp/wayland.tar.xz' | sha256sum -c - \
 && tar -C /tmp -xf /tmp/wayland.tar.xz && meson setup /tmp/wb /tmp/wayland-1.26.0 --prefix=/usr -D libraries=false \
      -D documentation=false -D tests=false -D dtd_validation=false \
 && ninja -C /tmp/wb install && rm -rf /tmp/wb /tmp/wayland*
# ... and Mesa wants the wayland libraries to be the scanner's version
RUN apt-get update && apt-get install -y --no-install-recommends libffi-dev:armhf && rm -rf /var/lib/apt/lists/* \
 && curl -fL -o /tmp/wayland.tar.xz https://gitlab.freedesktop.org/wayland/wayland/-/releases/1.26.0/downloads/wayland-1.26.0.tar.xz \
 && echo '64176eaa46e4969903e286f8e5ef8331affc17fdf03ac9b58381d2b23162b7a3  /tmp/wayland.tar.xz' | sha256sum -c - \
 && tar -C /tmp -xf /tmp/wayland.tar.xz \
 && printf "[binaries]\nc = 'arm-linux-gnueabihf-gcc'\nar = 'arm-linux-gnueabihf-ar'\nstrip = 'arm-linux-gnueabihf-strip'\npkg-config = 'pkgconf'\n[host_machine]\nsystem = 'linux'\ncpu_family = 'arm'\ncpu = 'armv7'\nendian = 'little'\n[properties]\npkg_config_libdir = ['/usr/lib/arm-linux-gnueabihf/pkgconfig']\n" >/tmp/armhf.ini \
 && meson setup /tmp/wb /tmp/wayland-1.26.0 --cross-file /tmp/armhf.ini --prefix=/usr --libdir=lib/arm-linux-gnueabihf \
      -D scanner=false -D documentation=false -D tests=false -D dtd_validation=false \
 && ninja -C /tmp/wb install && rm -rf /tmp/wb /tmp/wayland* /tmp/armhf.ini
