# DuoDeck's Proton

Valve's Proton 11.0-3 for ARM64 (`proton-11.0-3`, commit in `build.sh`) with five patches and DXVK-Sarek 1.14.1's `d3d11`,
`d3d10core` and `dxgi` in its DXVK folder. `duodeck-components` maps it to installed Windows-only games at each Steam start ([games.md](../../docs/games.md#windows-games)).

| Patch | Why |
| --- | --- |
| `proton/0001` leaves unchanged copies in the prefix alone | Stock Proton copies about 115 MB of DLLs into the prefix at every start, which the SD card takes 15-25 s to write back. A copy whose size and modification time match is kept. |
| `proton/0002` adds `PROTON_USE_WINED3D9=1` | Keeps `d3d8` and `d3d9` on Wine's own while DXVK runs the rest. WineD3D cannot do Direct3D 10 and 11 on this GPU and Sarek's `d3d9` is 15-23 % slower than WineD3D's in the test programs, though some 32-bit games are far faster on Sarek via `duodeck-sarek` ([games.md](../../docs/games.md#direct3d-10-and-11-games-dxvk-sarek)). The folder's `d3d8` and `d3d9` are Valve's, so `PROTON_USE_WINED3D9=0` alone finds no GPU. |
| `wine/0001` waits up to 60 s for `explorer.exe` | Explorer took up to 37 s on a busy card; after the 10 s wait a process has no display driver. |
| `wine/0002` gives a terminated process 4 s before `SIGKILL` | With 0.5 s a game that quit normally made Proton exit with 247. |
| `wine/0003` copies only what a 32-bit program's buffer mapping needs | Wine's 32-bit OpenGL layer maps through a bounce buffer, which it filled and copied back whole at each map. WineD3D maps 512 KB and flushes 96 bytes per draw, so Hotline Miami's original engine copied 1 MB per draw. Now a mapping is filled only when its old contents can be read or must survive, and an explicitly flushed one copies back only the flushed ranges: 0.8 to 20 fps at its first prompt. |

`PROTON_USE_WINED3D9=1` is the default through `user_settings.py` (`rootfs/overlay/usr/lib/duodeck/proton/`, linked into
the tool), which also skips Steam's install-script run when it has nothing to do.

## Build

`build.sh` needs Docker and about 32 GB free; on macOS the build runs in an arm64 Linux container. The Direct3D DLLs
come from `tools/build-d3dtests.sh`. `build.sh` applies the patches to Valve's source, builds Proton's `redist`, swaps in
Sarek's DLLs, packs `out/duodeck-proton/duodeck-proton-11.0-3.tar.xz` and builds the pacman package from it
(`PKGBUILD`, installed in `/usr/share/steam/compatibilitytools.d/duodeck-proton`, 1.9 GiB, 367 MB compressed).
`build.sh check` only applies the patches. To change only those three Wine files without a full rebuild, `build.sh parts` builds `wineserver`, `win32u.so` and
`opengl32.so` in Valve's SDK image (stripped as the full build does) and `build.sh repack` swaps them into the existing
tarball and builds the package.

Valve's Proton is BSD-3-Clause, Wine LGPL-2.1-or-later, DXVK-Sarek zlib; the licence files are in the package
(`/usr/share/licenses/duodeck-proton`).
