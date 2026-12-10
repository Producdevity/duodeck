# Components

`duodeck-components` lets a game run with another Direct3D layer, FEX build, GPU driver or Proton build, chosen per
game or for all games, and puts it back to the default with one command. It never changes system files or Valve's Proton:
everything lives in `~/.local/share/duodeck/components` of the `steam` user.

## Using it

Steam lists DuoDeck's tools under a game's Properties > Compatibility:

| Tool in Steam's list | What the game gets |
| --- | --- |
| Proton 11.0-3 (DuoDeck) | [packages/duodeck-proton](../packages/duodeck-proton/README.md), as shipped; the default for Windows-only games. Nothing from this page applies |
| Proton 11.0 (ARM64) | Valve's build, all Direct3D on WineD3D. Nothing from this page applies |
| Proton 11.0-3 (DuoDeck) + chosen components | The components chosen with `set` for this game, else the global choice, else DuoDeck's Proton as shipped |
| Proton 11.0-3 (DuoDeck) + DXVK-Sarek 1.14.1 (ARM64EC), + FEX (DuoDeck) 2612-4, + Mesa (DuoDeck) 26.3.2, one per installed Direct3D, FEX and Mesa build | That build, plus the other choices made with `set` |
| Proton 11.0 (ARM64) + chosen components, GE-Proton 11-14 + chosen components, one per other ARM64 Proton | That Proton with the components chosen with `set` |

To add builds, open the bottom screen's DuoDeck page, or use the commands below. Steam runs a Direct3D driver
query through every tool it did not install, at each start. DuoDeck's tools answer it at once without starting Wine,
which under FEX took over a minute per tool and slowed Steam's start; Valve's Proton reports no shader cache for this
GPU either.

Back to a Proton build as shipped: pick Proton 11.0-3 (DuoDeck) or Proton 11.0 (ARM64), or reset one kind with
`duodeck-components set <appid> <kind> default`.

The launch option `duodeck-sarek %command%` ([Running games](games.md#direct3d-10-and-11-games-dxvk-sarek)) keeps working
with DuoDeck's and Valve's Proton. With a `duodeck-components` tool it steps aside and the components decide.

The first start through a new tool takes longer: Proton links the game's prefix to the copy's files once. TIS-100
showed its window after 115-120 s the first time and after 45 s the next time (105 s with Valve's Proton).

A game's component choices are part of its [profile](profiles.md): `set <appid> <kind> <version>` writes them there, and
for a game that has a profile they also apply when Steam runs the game with DuoDeck's or Valve's Proton, not only with a
`duodeck-components` tool (the hook in `user_settings.py` starts Proton again from a copy of its folder).
The global choice still applies only through DuoDeck's tools. The tool list also holds `duodeck-linux-scout` for
Linux games on Steam's runtime; it has no components, only the profile.

Steam reads its tool list when it starts. After an install that adds a tool, `steam_restart_needed` is `true` and
the new tool shows up after Steam restarts. Per-game choices made with `set` need no restart.

```sh
duodeck-components overview                       # what is installed, chosen and available
duodeck-components available dxvk                 # releases that can be installed
duodeck-components install dxvk stable            # newest working release; or a version from `available`
duodeck-components set 370360 dxvk sarek-1.14.1   # for one game (Steam app ID); `global` for all games
duodeck-components set 370360 dxvk default        # back to the global choice, then the Proton build's own
duodeck-components remove dxvk sarek-1.14.1
duodeck-components config auto_update.dxvk on     # a daily timer installs newer builds of what is installed
```

The command runs as `steam` (root is switched to `steam`). A game's last start through a DuoDeck tool is recorded in
`launches/<appid>.json`: which components it got, the Proton folder, and the environment that was set, each value with
where it came from (the profile layers are in [Game profiles](profiles.md#the-launch-record)).

## What is offered on the RG DS

The Mali-G52 (Bifrost) runs PanVK, which reports Vulkan 1.3 but lacks features most Vulkan translation layers require
([the list](panvk-dxvk.md#features-panvk-lacks-here)). Verdicts below come from test programs run under Proton 11.0
(ARM64) on the RG DS.

| Build | Direct3D 11, 64-bit | Direct3D 9, 32-bit | Notes |
| --- | --- | --- | --- |
| The Proton build's own (WineD3D on Panfrost OpenGL) | fails: `CreateVertexShader` at feature level 9_3 | 53.4 fps | Direct3D 9 on DuoDeck's Proton too |
| DXVK-Sarek 1.14.1 ARM64EC (built in) | 44.6 fps | - | 64-bit games run it natively |
| DXVK-Sarek 1.14.1, 1.14.0 | 43.0, 42.9 fps | 1.14.1: 39.5 fps | x86-64 DLLs, run under FEX |
| DXVK-Sarek 1.13.0 | 35.7 fps | - | |
| DXVK-Sarek async 1.12.0 | 44.4 fps | - | `DXVK_ASYNC=1` in the launch options turns async on |
| DXVK-Sarek 1.11.0 and 1.10.9 | fails: "Requested feature level not supported" | - | 1.11.0 only with `--force` |
| DXVK 1.10.3 | fails: no feature level | fails | not offered |
| DXVK 2.7.1 and 3.2 | fails: "Device does not support required feature 'fillModeNonSolid'" | - | only with `--force` |

The FEX and Mesa builds also ran Direct3D 9 and 11 test programs, with median frame times within 5 % of each other: FEX
2611.1, 2612 and 2612-4 (DuoDeck), Mesa 26.3.2 with and without DuoDeck's patches, Mesa's main branch of 2026-12-09 and
mali-panvk.

fps are 8 s averages of a small test scene, so they compare builds, not games. Dashes were not run.

With GE-Proton 11-14 as the base (`GE-Proton 11-14 + DuoDeck`) the same test programs ran: DXVK-Sarek 1.14.1 ARM64EC
42.1 fps (Direct3D 11, 64-bit) and WineD3D 51.8 fps (Direct3D 9, 32-bit).

Not offered:

| Candidate | Why not |
| --- | --- |
| dxvk-gplasync | A patch set on top of DXVK 2.x, which rejects the GPU: 12 required Vulkan features are missing |
| VKD3D-Proton (Direct3D 12) | Needs DXVK 2.x's `dxgi`, which rejects the GPU (`fillModeNonSolid`), so `CreateDXGIFactory1` fails; it also requires `bufferDeviceAddress`, which PanVK reports as missing here. Direct3D 12 games get Wine's own vkd3d with `PROTON_USE_WINED3D=1`, which creates a device at feature level 11_0 only, below what most Direct3D 12 games ask for |
| Box64 | Proton for ARM64 runs x86 Windows code with FEX inside Wine; Box64 has no part in that. x86 Linux games run under FEX (`sxx-fex`) |
| x86-64 Proton builds (Valve's, GE's x86_64) | Need an x86-64 Wine. Only ARM64 Proton builds can be a base |

## Kinds

**Direct3D 8-11 (`dxvk`).** A set of DLLs (`d3d8`, `d3d9`, `d3d10core`, `d3d11`, `dxgi`) that replaces Proton's
DXVK for the game. 64-bit games get the ARM64EC DLLs when the release has them (they run natively), else the x86-64
DLLs (run under FEX, about 12 % slower in our test); 32-bit games get the x86 DLLs. Choosing a Direct3D layer turns
WineD3D off for that game. Without a choice a game gets its Proton's own: DuoDeck's Proton splits Direct3D 8 and 9
(WineD3D on Panfrost's OpenGL) from 10 and 11 (Sarek); Valve's and GE's run all on WineD3D, where Direct3D 10 and 11
games fail. DXVK-Sarek 1.14.1 for ARM64EC ships with DuoDeck and cannot be removed.
For 32-bit games `DXVK_LOG_LEVEL` is always `none`, even when the launch options set it: TIS-100 with Sarek's 32-bit
DLLs exited before its first frame with `DXVK_LOG_LEVEL=info` and ran with `none`. `launches/<appid>.json` lists the
value that was replaced under `overridden`.

**x86 emulation (`fex`).** FEX's two Wine DLLs (`libarm64ecfex.dll` for 64-bit, `libwow64fex.dll` for 32-bit) and
their Unix libraries, replacing the ones inside Proton. `fex-<version>` is the upstream release; `fex-duodeck-<version>`
adds the patches of [packages/duodeck-fex-emu](../packages/duodeck-fex-emu), which made no measurable difference in
those programs.

**GPU driver (`mesa`).** Panfrost (OpenGL) and PanVK (Vulkan) built from a Mesa release or from Mesa's main branch.
Only the game uses it: Steam, gamescope and other games keep the system Mesa. The game's Vulkan and EGL loaders are
pointed at the component's files. `mesa-duodeck-<version>` is the system's own version and patches
([packages/mesa](../packages/mesa)), `mesa-<version>` the same release without them or a build of Mesa's main branch, and
`mesa-mpanvk-<commit>` the [mali-panvk](compatibility-parity.md#jimvulkanmali-panvk) fork: Vulkan only, with geometry
shaders and tessellation, 2-4 % slower and with higher memory use.

**Proton (`proton`).** GE-Proton's ARM64 builds, as a base for DuoDeck's tools. Valve's Proton stays Steam's to
install and update; DuoDeck's own is a package. An installed build gets DuoDeck's `user_settings.py` (profiles and the
install-script skip, [games.md](games.md)).

## Where builds come from

- DXVK-Sarek and GE-Proton: the projects' GitHub releases. A download is installed only when its SHA-256 matches the
  digest GitHub publishes for the release asset; releases without one are refused.
- FEX and Mesa: neither project publishes ARM64 binaries of these parts, so DuoDeck builds them from pinned sources and
  publishes them as assets of one GitHub release, tagged `components`, checked the same way.

| Asset | Made by |
| --- | --- |
| `fex-<version>.tar.xz`, `fex-duodeck-<version>.tar.xz` | `components/fex/build.sh`, with `--duodeck` for the patched one |
| `mesa-<version>.tar.xz`, `mesa-duodeck-<version>.tar.xz` | `components/mesa/build.sh <tag or main>`, with `--duodeck` for the patched one |
| `mesa-mpanvk-<commit>.tar.xz` | `components/mesa/build-mali-panvk.sh` |

The scripts write to `out/components/`. Uploading a file to that release offers it to every device; a build of your own
installs with `duodeck-components install <kind> auto --file <tarball> --sha256 <hash>`.

## Safety

- A download goes to a temporary file and is checked before it is unpacked. Archives are unpacked with Python's
  `data` filter (no absolute paths, no links out of the folder, no device files) into a temporary folder that is
  renamed into place only when complete. A failed install leaves nothing behind.
- Free space is checked before the download and again before unpacking, keeping 512 MB free.
- Proton's folder is never written. A game's start builds a copy of it out of symbolic links with the chosen files
  in place (`farms/`), and Proton runs from there. When any step of that fails, the game starts with the tool's Proton
  unchanged and the reason is in `launches/<appid>.json`.
- Steam's own interface never loads a component: only games started through a DuoDeck tool do. A broken GPU driver
  build can break those games, not Steam.
- A component chosen for a game cannot be removed without `--force`, which puts those games back to the default.
  Removing a Direct3D layer or Proton that has its own tool leaves the tool in place for games that use it; they
  then start with the default components or the default Proton.

## For the bottom screen

Every command takes `--json` and prints one JSON object with `"ok"`. Errors are `{"ok": false, "error": {"code",
"message"}}`; codes include `not_available`, `not_installed`, `in_use`, `builtin`, `checksum`, `unverified`,
`does_not_work`, `no_space`, `network` and `busy` (another install or removal is running).

Long installs:

- `install ... --progress` prints one JSON line per step, `{"event": "progress", "phase": "download"|"check"|"unpack",
  "done": bytes, "total": bytes}`, and ends with `{"event": "done", "ok": true, "result": {...}}` or the error.
- `install ... --background` returns `{"ok": true, "job": "<id>"}` at once; `status --job <id>` then reports `state`
  (`running`, `done`, `failed`), `phase`, `done`, `total`, and `result` or `error`. `jobs` lists those of the last day.

`overview` returns everything one page needs: per kind its installed builds, every build that can be shown with an
Install or Remove button (`builds`), newer builds of installed ones (`updates`), the global choice and the auto-update
setting; plus free space and `steam_restart_needed`. `status <appid>` returns a game's choices, the Steam tool it
uses, and its last launch.
