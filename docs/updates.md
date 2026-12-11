# System updates

The DuoDeck page of the bottom screen updates DuoDeck itself to a newer release, without writing the card again. Games,
saves, Steam, Wi-Fi, Bluetooth pairings and settings stay.

## Using it

- **Check for updates** looks at the [releases](https://github.com/Producdevity/duodeck/releases). DuoDeck also looks by
  itself five minutes after a start and every six hours.
- **Pre-releases** off: only full releases are offered. On: pre-releases too. There are no nightly builds.
- **Update to X** downloads the new image (about 1 GB) and its checksum; it continues where it stopped if the network
  drops. **Cancel** stops it.
- **Restart and install** (press twice) restarts into the installer, which shows its progress on the top screen. It
  waits for a charger or 30 % battery, writes the new system and starts it.
- The new version is kept once Steam has run for a minute. If it fails to start three times, the installer puts the
  previous version back and the page says so. That version is not offered again.

Updates need a card written from a release image that has the updater (later than v0.1.3), with its `duodeck-home`
partition. Earlier cards and development builds need to be written once more ([install.md](install.md)).

## How it works

`duodeck-update` (`/usr/local/bin`) does the work on the running system. Requests from the bottom screen and Steam go
through `/run/duodeck-update/request` (`duodeck-update.path`); progress is in `/run/duodeck-update/status.json`, which
`duodeck-update status` prints.

1. **Download.** `duodeck-update-download.service` fetches `duodeck-<version>-<device>.img.xz` of the new release and of
   the running one into `/home/.duodeck-update/images/`, and checks both against the release's `SHA256SUMS`. The running
   release's image is the way back.
2. **Stage.** It unpacks the new boot partition to `/home/.duodeck-update/boot-<version>/`, copies the new installer to
   `/boot/update/initrd` and makes the `update` entry of `extlinux.conf` the default. That entry is the DuoDeck entry
   with the installer as its initramfs.
3. **Install.** The installer (`usr/lib/duodeck/update/init`, busybox) saves the files listed in
   `usr/lib/duodeck/update/keep` that this device changed or added, then streams the new root partition out of the
   image onto the root partition, puts the saved files back, merges user accounts and replaces the boot files. The old
   `KERNEL` and `extlinux.conf` are replaced last.
4. **Trial.** The new system starts through the installer up to three times. `duodeck-update-boot.service` sets the
   default back to the DuoDeck entry once `steamwebhelper` or `labwc` has run for 60 seconds, refreshes the
   `known-good` kernel and removes what is no longer needed.
5. **Rollback.** On the fourth start the installer writes the previous image back the same way.

The installer keeps its place in `/home/.duodeck-update/state` and `progress`, so a power loss during a write starts
that write again. A file the image itself ships is carried over only when it differs from the image's copy, listed in
`/usr/share/duodeck/update/pristine` (`tools/update-parts.sh`).

`DUODECK_UPDATE_FEED` points `duodeck-update` at another release list (GitHub's API format) for testing.

## Limits

- The new root must fit the root partition (12 GiB after the first start).
- The new and the running release's images are both kept until the new one is accepted: about 2.5 GB free in `/home`.
- An update cannot change the partition layout, U-Boot or the installer that runs it; those take a new card.
