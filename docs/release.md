# Making a release

Releases are published on [GitHub Releases](https://github.com/Producdevity/duodeck/releases) and tagged
`v<version>`. Versions follow semantic versioning with a pre-release suffix while DuoDeck is in alpha:
`0.1.0-alpha.1`, `0.1.0-alpha.2`, and so on.

## 1. Build

```bash
tools/release.sh 0.1.0-alpha.1            # builds from HEAD; a commit can follow the version
```

`release.sh` builds in a git worktree of the commit, so uncommitted files never end up in a release. It
reuses the kernel, the packages under `packages/`, the FEX root and DXVK-Sarek from `out/` when their sources have no
uncommitted or untracked changes; otherwise it builds them again. `--rebuild` builds them all. It then builds the
root filesystem and the image with `SSH_KEY=` (no key) and `DUODECK_VERSION=<version>`, and runs
`tools/verify-image.sh`. That script fails the release if the image holds an SSH key, host keys, a pacman keyring, a
machine ID, network secrets or an unlocked account, or if a service a first start needs is missing.

Everything lands in `out/release/<version>/`:

| File | Upload |
| --- | --- |
| `duodeck-<version>-anbernic-rg-ds.img.xz` | yes |
| `SHA256SUMS` | yes |
| `duodeck-<version>-anbernic-rg-ds.packages.txt` | yes |
| `duodeck-<version>-sources.tar` or its `.partNN` files, with `SOURCES.md` | yes |
| `duodeck-<version>-anbernic-rg-ds.img`, `COMMIT`, `src/` | no |

`SHA256SUMS` lists every file in the release, the uncompressed `.img` too. GitHub refuses release files of 2 GiB or
more: the source archive is split into parts of 1900 MiB, and `release.sh` fails if any file to upload is too big.

`tools/release-sources.sh` needs about twice the bundle's size in free disk space, and `release.sh` stops it
cleanly if space runs low. `--no-sources` skips it; run it later with the same version and commit.

`build-rootfs.sh` tags its result `duodeck-rootfs`, so a release build replaces the development one.

DuoDeck's ScreenScraper developer ID is a build secret, never in the repository: `ScreenScraperDevId=` and
`ScreenScraperDevPass=` lines in `~/.config/duodeck-build/screenscraper-developer` (or the file named by
`DUODECK_SCREENSCRAPER_DEVELOPER`). Without it the build warns and ScreenScraper is off in the image.

## 2. Test

Write the `.img.xz` to a fresh card and follow [the install guide](install.md) from start to finish on an RG DS
that has never run that card. Publish only when every step behaves as the guide says.

## 3. Publish

1. Tag the commit in `COMMIT`: `git tag -a v<version> <commit> -m "DuoDeck <version>"`, and push the tag.
2. Create a GitHub release for the tag, marked as a pre-release while in alpha. Its text is
   `docs/release-notes/v<version>.md`.
3. Upload the files marked "yes" above.
4. Download the `.img.xz` from the release page and check it against `SHA256SUMS`.

`/etc/duodeck-release` on the card holds the version, and development builds say `dev`. DuoDeck has no OS updater yet.
