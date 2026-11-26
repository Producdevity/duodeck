# Arch Linux ARM userspace. BASE is the official rootfs tarball, imported by tools/build-rootfs.sh.
ARG BASE=scratch
FROM debian:trixie-slim AS tools
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev linux-libc-dev
COPY src/ /src/
RUN gcc -O2 -Wall -Wextra -Werror -static -s -o /duodeck-screenshot /src/duodeck-screenshot.c

FROM ${BASE}
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]
# The tarball's kernel, initramfs tooling and full firmware set are replaced by ours. pacman's own sandbox
# does not work inside a container build.
RUN pacman-key --init && pacman-key --populate archlinuxarm \
 && pacman -Rdd --noconfirm $(pacman -Qq | grep -E '^(linux-aarch64|linux-firmware.*|mkinitcpio.*)$') \
 && pacman -Syu --noconfirm --needed --disable-sandbox \
      openssh iwd zram-generator linux-firmware-realtek mesa vulkan-panfrost \
      inputplumber polkit python \
 && pacman -Scc --noconfirm --disable-sandbox && rm -rf /boot/* /var/cache/pacman/pkg/*
# The tarball ships accounts with well-known passwords. Login is by SSH key only.
RUN userdel -r alarm && usermod -p '!' root
RUN sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && locale-gen \
 && echo LANG=en_US.UTF-8 > /etc/locale.conf && ln -sf /usr/share/zoneinfo/UTC /etc/localtime
COPY overlay/ /
COPY --from=tools /duodeck-screenshot /usr/local/bin/
RUN systemctl enable sshd iwd systemd-networkd systemd-resolved systemd-timesyncd \
      duodeck-wifi.service duodeck-bootlog.timer inputplumber.service \
 && systemctl disable systemd-networkd-wait-online.service \
 && systemctl mask systemd-firstboot.service sleep.target suspend.target hibernate.target \
      hybrid-sleep.target suspend-then-hibernate.target \
 && rm -f /etc/ssh/ssh_host_*
