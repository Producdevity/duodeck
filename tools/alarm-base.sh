# Sourced by the package builds: ensure_alarm_base <repository root> imports the Arch Linux ARM rootfs
# (cache/alarm.tar.gz, signature checked) as the Docker image duodeck-alarm-base when that image is missing.

ensure_alarm_base() {
  local root=$1 f
  local url=http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
  local key=68B3537F39A313B3E574D06777193F152BDBE6A6
  mkdir -p "$root/cache"
  docker image inspect duodeck-alarm-base >/dev/null 2>&1 && return 0
  for f in alarm.tar.gz alarm.tar.gz.sig; do
    [ -f "$root/cache/$f" ] || {
      curl -fL -o "$root/cache/$f.part" "$url${f#alarm.tar.gz}"
      mv "$root/cache/$f.part" "$root/cache/$f"
    }
  done
  docker run --rm -v "$root/cache:/cache:ro" debian:trixie sh -ec "
    apt-get update -qq && apt-get install -qq -y gnupg curl ca-certificates >/dev/null
    curl -fsS 'https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$key' | gpg -q --import
    gpg --status-fd 1 --verify /cache/alarm.tar.gz.sig /cache/alarm.tar.gz | grep -q 'VALIDSIG $key'"
  docker import --platform linux/arm64 "$root/cache/alarm.tar.gz" duodeck-alarm-base >/dev/null
}
