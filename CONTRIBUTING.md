# Contributing

Contributions are welcome: bug reports, fixes, game and emulator results, support for more handhelds and
performance work.

## Understand what you submit

Be ready to explain every line you add or remove, and why, in your own words. AI assistants
are fine to use: review what they write as you would anyone else's code, and say in the pull
request that you used one. If you can't explain a change yet, open an issue or a draft pull
request and ask; that is a good way to start.

## Pull requests

- Keep each pull request to one change a reviewer can read line by line. Keep related changes
  together and unrelated ones apart.
- Fix a reported problem or a clear gap. For larger features, open an issue first to agree on
  the approach before building it.
- Follow the surrounding code. Files for one handheld go in `devices/<vendor>-<model>/`.
- Say in your own words what the change does and how you tested it. For performance changes,
  include before/after numbers, how many runs, and the device.

## Testing

- Build the image with `tools/build-image.sh` and boot it on the device, or say what you couldn't
  test.
- `tests/run.sh` runs the tests that need no device, network or container: every script and unit in the image
  parses, and the scripts that read the hardware are checked against stand-ins for it. Add a `tests/<name>-test.sh`
  or `tests/<name>-test.py` that exits 0 when it passes.
- `tools/test-emulators.sh` checks the emulator and Steam library tools in a container.
- `lua tools/test-setup.lua` checks the first-start setup screen's parsers without LÖVE.

[Making a release](docs/release.md) lists the steps and checks for a release image.

## Game data

Keep game files out of the repository: ROMs, disc images, BIOS files, saves, Steam's own files
and screenshots of games. Players supply their own.

## License

Contributions are licensed under the GNU General Public License v3.0 or later, like the rest of
the project.
