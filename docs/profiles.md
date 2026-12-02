# Game profiles

A profile holds what one game needs to run well on the RG DS: FEX settings, environment variables, game arguments,
files, and Proton components. It replaces long launch options typed by hand. DuoDeck ships profiles for the games it
has measured and applies them at each start, whichever way Steam runs the game.

A shipped profile holds compatibility and runtime settings only: games keep their own resolution and graphics
settings, and DuoDeck never lowers quality by default. Settings that do lower it are your own choice, set in your
override ([Portal](games.md#lower-settings-opt-in) has an example). A profile never touches saves, and Steam's launch
options still win over it.

## Where profiles live

| What | Path |
|---|---|
| Shipped by DuoDeck (replaced by image updates) | `/usr/share/duodeck/profiles/<appid>.json`, files in `profiles/files/`; refinements for a SoC or a device in `profiles/<soc>/` and `profiles/<device>/`, same layout |
| Yours (kept across updates) | `~/.local/share/duodeck/profiles/<appid>.json`; it holds only the keys you changed, `null` removes a shipped key |
| Last launch of each game | `~/.local/share/duodeck/components/launches/<appid>.json`; the last 20 are in `<appid>.history.jsonl` |

Shipped today: Half-Life (70) and Portal (400), both on the Linux runtime route, with FEX settings only. Every key,
as an illustration:

```json
{
  "schema": 1, "appid": 12345, "name": "Example", "revision": 1,
  "route": {"steam_tool": "duodeck-linux-scout", "kind": "linux-runtime"},
  "components": {},
  "fex": {"tso": false, "gl_thunks": true, "glthread": true, "multiblock": true},
  "env": {},
  "args": {"exe": "hl2.sh", "add": ["-novid"]},
  "files": [{"path": "portal/cfg/example.cfg", "source": "12345/example.cfg"}],
  "resolution": null, "notes": "...", "evidence": ["docs/games.md"]
}
```

`fex` keys: `tso` (`FEX_TSOENABLED`), `x87_reduced_precision`, `gl_thunks` (FEX's OpenGL pass-through to the
handheld's driver), `glthread` (Mesa's GL worker thread), `multiblock`. How each reaches FEX depends on the route
(below); a key a route cannot use is logged as ignored, for example `gl_thunks` under Proton. `components` takes the
same kinds and versions as `duodeck-components set`. `args.add` goes right after the game's executable (`args.exe`;
the end of the command when absent), so the game's own and Steam's arguments come later and win. A Source game stops at
512 characters of command line; `profile check` warns past about 450.

## Which value wins

Lowest first: `session.conf`, the shipped profile (common, then the SoC's, then the device's; a missing one is
skipped), your override, Steam's launch options. The SoC and device come from `/etc/duodeck/device` (`DEVICE=`,
`SOC=`, written by the image build from `devices/<name>/device.conf`); `DUODECK_DEVICE` and `DUODECK_SOC` override it
in tests. Layers merge key by key, `null` removes a key, and a list is replaced: a device file that changes `args.add`
or `files` must restate the whole list. A device's `files` sources are looked up in its own folder, then the SoC's,
then the common one. A profile variable goes in
when the variable is unset or still holds the `session.conf` value. Otherwise a launch option set it, its value
stays and the launch record says so (`"from": "launch_options"`, with the profile's value). A launch option that sets
the FEX settings (`STEAM_COMPAT_FEX_CONFIG`, `FEX_APP_CONFIG`) keeps FEX's side of the profile out of the way.

Two switches always work: the launch option `DUODECK_PROFILE=0 %command%` for one game, and `DUODECK_PROFILES=0` in
`/etc/duodeck/session.conf` for all.

## How a profile reaches the game

| Route | What runs | Where the settings go |
|---|---|---|
| Linux game on Steam's runtime (Half-Life, Portal) | the tool `duodeck-linux-scout` runs `duodeck-components launch-linux` | environment as usual; FEX's multiblock and pass-through in a FEX app config file in the game's `compatdata/<appid>/fex-emu/` (FEX ignores a file it cannot see in the container, and `fex-compat-tool` writes its own with multiblock off unless `FEX_APP_CONFIG` is set) |
| Windows game on Valve's Proton | `user_settings.py`, which Proton loads at start-up | environment and arguments set before Proton starts; components, when the profile names any, from a copy of Proton's folder |
| Windows game on a DuoDeck tool | `duodeck-components launch` | the same, and the components' own variables |
| Linux game with no tool (Steam's "native" setting) | `fex-binfmt`, which the kernel runs for x86 programs | reads `profiles/.rendered/<appid>.env`, which `duodeck-components profile render` writes at each Steam start and after each change |

The first hook of a launch sets `DUODECK_PROFILE_APPLIED=<appid>`; later hooks of the same launch do nothing.

### Why a tool of its own on the runtime route

Steam wraps its own tools in layers: the FEX tool, the container runtime (soldier), and scout inside it. A Linux
compatibility tool of a program's own is run alone, without them (checked on the device: for Half-Life the reaper
started `duodeck-linux-scout/run waitforexitandrun -- hl.sh -steam` with nothing around it). So the tool builds the same
chain: it reads `commandline` from the `toolmanifest.vdf` of each layer (FEX-Emu, SteamLinuxRuntime_soldier,
SteamLinuxRuntime), sets `STEAM_COMPAT_TOOL_PATHS` and `STEAM_COMPAT_MOUNTS` as Steam does, and runs it. Valve's
runtime changes are followed because the command lines come from the manifests at each launch. A launch option on such
a game still works, because the tool changes nothing the options set.

The alternative, a fixed launch option `duodeck-run %command%`, was not needed.

## Commands

```
duodeck-components profile list                  # profiled games: route, Steam's tool, last launch, warnings
duodeck-components profile show APPID            # the effective profile, each value with its origin
duodeck-components profile set APPID KEY VALUE   # fex.tso off | env.NAME 1 | components.dxvk sarek-1.14.1 | args.add ...
duodeck-components profile unset APPID KEY
duodeck-components profile edit APPID            # $EDITOR on your override, checked on save
duodeck-components profile reset APPID           # remove your override (kept in profiles/.trash)
duodeck-components profile off APPID             # every layer off for this game; `on` undoes it
duodeck-components profile apply APPID|--all     # place files; queue the Steam tool for the next Steam start
duodeck-components profile migrate [APPID...] [--apply]   # sort hand-typed launch options into profiles
duodeck-components profile check                 # all profiles: errors, warnings, files, Steam's tool
duodeck-components status APPID                  # components, profile, tool mismatch, last launch
```

All take `--json`. Steam's files (`config.vdf`, `localconfig.vdf`) are edited only while Steam is stopped:
`apply` and `migrate --apply` queue the change in `profiles/.pending.json`, and `duodeck-steam` writes it at the
next Steam start (with a `.duodeck.bak` copy), before Steam starts.

`profile set 370360 components.dxvk sarek-1.14.1` and `duodeck-components set` write the same thing: a game's
component choice is part of its profile. Components now apply under Valve's Proton as well as under DuoDeck's tools,
for a game that has a profile.

## Migration

`profile migrate` reads each account's `LaunchOptions` and sorts them: `VAR=x` before `%command%` into `env` (or
`fex.*` for known keys), words after it into `args.add`, `duodeck-sarek` into `components.dxvk`. Anything it does not
know stays in the launch options and is reported. With APPIDs it looks at those games only. Without `--apply` it prints the plan and writes nothing.

## Files

A profile may place files in a game's folder (a config file for the game's engine). They pass a guard: a relative path inside the
install folder, no `..`, no link out; never under `userdata`, `compatdata` or `steamapps`; never a save path
(`save/`, `*.sav`); never a file listed in the game's `remotecache.vdf`; and only a file DuoDeck placed itself, checked
by its sha256 in `profiles/.placed.json`. An identical file already there is adopted; a different one is left and
reported.

## The launch record

`launches/<appid>.json`: time, hook, route, the IDs Steam gave the launch, the device, the profile layers (with their scope and sha256),
each variable with where it came from, the arguments added, the files, the FEX app config, warnings and errors. The
native hook writes `launches/<appid>.native.log` instead. `status` shows the last launch and flags a game whose
Steam tool is not the profile's.

## Failure modes

- A broken profile (JSON error, unknown key, forbidden path) is skipped with the reason in the record; the game
  starts as it would without it.
- The runtime or FEX tool is missing: `duodeck-linux-scout` prints which one and exits; pick another tool in Steam.
- Steam picks another tool for the game: the Proton and native hooks do not depend on that; on the runtime route the
  profile does not apply and `status` shows the mismatch. `profile apply` maps the game back.
- `resolution` (`WIDTHxHEIGHT`) runs the game through `duodeck-res` on the Linux runtime and native routes, which
  set the game's X server to that size and put it back at exit. Under Proton the hook runs inside the container, which
  cannot set it: the record says so, and the launch option `duodeck-res WxH %command%` still works there.
- Not checked on a device: a profile's `files` under Valve's Proton, and a non-Steam shortcut's launch ID (the hooks
  take `SteamAppId`, then `STEAM_COMPAT_APP_ID`, then `SteamGameId`, and ignore `0`).

## Checked on the RG DS (2026-12-01, Portal 2026-12-02)

| Route | Game | Result |
|---|---|---|
| Linux runtime | Half-Life | The profile with no launch options: 40.4 fps on average over six tram-ride windows, against 39.1 for the launch-option recipe in alternating runs ([Half-Life](games.md#half-life-goldsrc)) |
| Linux runtime | Portal | The profile (FEX settings only) against no profile, same launch options, at the game's own settings, opening cell: 16.4 / 6.2 / 6.2 fps (three runs) against 14.6 / 4.8 / 4.7 (two runs); the launch record shows the FEX config and variables, `portal/save` and the cloud `config.cfg` unchanged ([Portal](games.md#portal-source)) |
| Valve's Proton, hook | Balatro | A profile with one variable against none: the launch record named `user_settings`; start 82 and 54 s against 55 and 48 s (the first run was the first start after a Steam restart); menu 26.8 and 26.2 fps against 30.6 and 27.7 |
| Valve's Proton, components | TIS-100 | `profile migrate 370360 --apply` moved `duodeck-sarek %command%` into `components.dxvk`; with no launch options the game ran on Sarek (`PROTON_USE_WINED3D=0` and the profile's variable in the game's process): 58.3 and 58.7 fps against 56.6 with the launch option |
| Native, `fex-binfmt` | Into the Breach | The profile's variable reached the game; `launches/590380.native.log` says so |

Notes. File placement (the guard, and adopting an identical file) was checked on the device on 2026-12-01 with Portal's
`duodeck.cfg`, which is now only an opt-in; no shipped profile places files. One earlier TIS-100 run with the component showed no game window in eight minutes; the three that followed
started in 127-137 s, the same as the launch-option runs (137 s), and the other earlier run never left a
Steam launch dialog that waits for a press, which the later runs pressed. The cause of the slow one was not found. Balatro and Into the Breach
rewrite their own settings and log files at each start, with or without a profile; the saves of the four games with
saves (Half-Life `valve/SAVE`, Portal `portal/save` and the cloud copy of `config.cfg`, Balatro `1/*.jkr`, TIS-100
`save.dat`) had the same checksums and times afterwards.

