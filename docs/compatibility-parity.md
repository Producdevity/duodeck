# Windows-game compatibility against Armada

Goal: DuoDeck runs every Windows game that Armada runs on comparable hardware. Speed may differ; compatibility
should not. Checked on 2026-11-30. **V** = verified (source read, binary inspected or measured on the RG DS),
**A** = assumed.

## Decision needed

The cheap Sarek and default fixes (options 1 and 2 below) are done since 2026-11-30: they closed the gaps that have
nothing to do with the GPU (G1 to G3). The rest is GPU driver work: geometry shaders, stream output and tessellation in PanVK for Bifrost.
`JimVulkan/mali-panvk` ([section 3b](#3b-jimvulkanmali-panvk)) has that work for Bifrost. Built for Linux and
measured on 2026-12-01 ([3c](#3c-mali-panvk-on-the-rg-ds-measured-2026-12-01)): correct on Panfrost's kernel
driver, but 2 to 17 % slower and DREDGE runs out of memory with it. Decision: keep it unshipped, and build the
Sarek patch that skips draws needing a missing stage (option 3) next, unless a game turns up that needs geometry
shaders or stream output.

## 1. What Armada uses

Armada ([armada-os/armada](https://github.com/armada-os/armada) at `d6bf03d`, 2026-11-30) **supports no Mali or
Rockchip device** (V). Every supported device is a Qualcomm SoC: SM8250, SM8550, SM8650, SM7750 or SM8750
([supported devices](https://github.com/armada-os/armadaos.dev/blob/main/docs/devices/supported-devices.md),
`packages/kernel/dts`). The repository has no Panfrost, PanVK or mali_kbase driver. Its only Mali mention is a
MangoHud clock-reading patch. So "Armada on the same hardware" does not exist. The closest match is Armada's
weakest GPU, the Adreno 650 (SM8250), and that is the baseline used below.

| Part | Armada | DuoDeck |
| --- | --- | --- |
| GPU driver | Turnip and freedreno, from Fedora's Mesa 26.3.0 with 15 patches, nearly all for Adreno (`packages/mesa`) (V) | PanVK and Panfrost, Mesa 26.3.1 (V) |
| OpenGL | freedreno, OpenGL 4.6 on Adreno 6xx and 7xx (A) | Panfrost: OpenGL 3.1, GLSL 1.40, GLES 3.1 (V, `eglinfo` on the RG DS) |
| Proton | Default on SM8250: Proton-CachyOS 11.0-20261005 ARM64. On the others: Valve's Proton 11 ARM64, then Experimental, then CachyOS (`libexec/armada/device-env`). Also Armada Proton, which is Valve's Experimental 11.0-20261123b built from source with 3 patches (V) | Valve's Proton 11.0 ARM64. GE-Proton 11-14 through components (V) |
| Direct3D 8 to 11 | DXVK 3.1.1+ (Valve's pin). When the GPU lacks `descriptorIndexing` or `storageBuffer8BitAccess`, Proton switches the whole prefix to DXVK-Sarek on its own. Adreno 650 lacks `storageBuffer8BitAccess`, so SM8250 always runs Sarek (V, `armada-proton/patches/proton/0001`) | D3D8 and D3D9 on WineD3D (OpenGL 3.1), D3D10 and D3D11 on Sarek 1.14.1, chosen by the Direct3D version a game loads (`DUODECK_D3D11=sarek`, the default since 2026-11-30) (V) |
| Sarek build | 1.14.1 plus a README commit (`52a1b17`). Built for i386, x86-64 and ARM64EC, **with** `d3d10core`, `d3d8` and (i386 only) `ddraw`. One patch: DXVK's `__cdecl` fix for `__wine_dbg_output` (V) | 1.14.1: i386 and x86-64 with mingw-w64 gcc, ARM64EC with llvm-mingw, **with** `d3d10core` and `d3d8`, without `ddraw`. Two patches: no geometry shader in Sarek's own blit passes, and DXVK's `__cdecl` fix (V, `tools/d3dtest/sarek-in-container.sh`) |
| Direct3D 12 | VKD3D-Proton 3.1+ on Adreno 7xx (A: not tested here). On SM8250, Sarek's `dxgi` replaces DXVK's, and whether VKD3D-Proton still starts there is unknown | None (VKD3D-Proton refuses the GPU, see [components](components.md)) |
| Wine patch | Upstream fix: `GetNativeSystemInfo()` in an x86-64 process on ARM64 (Wine `c5a96a0b`). It is missing from Valve's `proton_11.0`, `experimental_11.0` and `bleeding-edge` (V) | Not present (V) |
| x86 Linux games | FEX with Vulkan, GL and drm thunks on by default, plus an x86 Turnip | `sxx-fex` (not compared in detail) |

Turnip's features on Adreno 650 (Mesa 26.3.0 `tu_device.cc`, V): geometry and tessellation shaders, transform
feedback, `multiViewport`, clip and cull distance, `fillModeNonSolid`, `depthBounds`, `multiDrawIndirect`,
descriptor indexing, `nullDescriptor` and `robustBufferAccess2`. It lacks only `storageBuffer8BitAccess`.
**On Adreno 650, Sarek therefore runs with every feature it can use. On the Mali-G52 it runs without most of them.**

## 2. What Armada runs that DuoDeck can't

| # | Gap | Cause | Kind |
| --- | --- | --- | --- |
| G1 | D3D10 and D3D11 games without any setting | Armada picks Sarek on its own. DuoDeck defaulted to WineD3D, which stops at feature level 9_3 (V) | Default. **Closed** 2026-11-30: Sarek is the default for D3D10 and 11; DREDGE reached its menu with no launch option |
| G2 | D3D10 games | DuoDeck's Sarek had no `d3d10core` (V) | Build option. **Closed** 2026-11-30: built with `d3d10core`; the 64-bit D3D10 test program ran at 39.8 fps |
| G3 | DXVK logging in 32-bit games, possibly other 32-bit crashes | DuoDeck's 32-bit Sarek (llvm-mingw) hung at its first log line. DXVK's fix: `__wine_dbg_output` is cdecl, called as stdcall (V) | Patch. **Closed** 2026-11-30: gcc build plus the patch; the 32-bit D3D11 test program logged 127 lines at 42.7 fps |
| G4 | Games that query the native CPU (some x64 launchers and installers) | Wine bug, fixed upstream, not in Valve's Proton (V). Which games it affects is not known | Patch |
| G5 | D3D10 and D3D11 geometry shaders | PanVK on Bifrost has none. The compiler crashes on `load_per_vertex_input` (V, DREDGE) | Driver |
| G6 | D3D10 and D3D11 stream output | No `VK_EXT_transform_feedback` on Bifrost (V). Sarek refuses `CreateGeometryShaderWithStreamOutput` (V, `d3d11_device.cpp:803`) | Driver |
| G7 | D3D11 tessellation (hull and domain shaders) | `tessellationShader = false` on every Mali (V). Sarek still reports feature level 11_1 (`GetMaxFeatureLevel`), so the game creates these shaders and then fails at draw time (A) | Driver |
| G8 | Clip and cull distance, several viewports, wireframe, depth bounds | Gated off for arch < 10 in Mesa main (V). Effects range from wrong pictures to compiler failures (A) | Driver |
| G9 | Windows and Linux OpenGL games that need OpenGL 3.2 or newer | Panfrost on Bifrost stops at OpenGL 3.1 because it has no geometry shaders (V) | Driver |
| G10 | Direct3D 12 | Needs real descriptor indexing, `nullDescriptor` and robustness2 on Bifrost, plus DXVK 2.x's `dxgi` (V for the missing features) | Driver, very large |

Why WineD3D stops at 9_3 (this was an open question in [panvk-dxvk.md](panvk-dxvk.md)). WineD3D's OpenGL renderer
needs GLSL 1.50 for shader model 4 (`shader_glsl_get_shader_model`, Wine master, V). Panfrost offers GLSL 1.40, so
WineD3D runs at shader model 3, which means feature level 9_3, and it then rejects a shader model 4 vertex shader
with `E_INVALIDARG`. WineD3D's Vulkan renderer does no better: feature level 10 needs `geometryShader`,
`multiViewport`, `pipelineStatisticsQuery` and clip and cull distance (`adapter_vk.c`, V). Zink cannot help either.
OpenGL 3.2 needs geometry shaders, so Zink on PanVK would also stop at 3.1 (A).

## 3. Ways to close the gaps

### Mesa, rechecked 2026-11-30 (V)

- Mesa main: on all GPUs, `geometryShader` depends on the driconf option `panvk_enable_gs_xfb`, and
  `tessellationShader` is always false. Bifrost's job-manager draw path (`jm/panvk_vX_cmd_draw.c`) still has no
  geometry shader launch: it uses `poly_heap` only for varyings. The CSF path also has the tessellation (TCS and
  TES) plumbing, but the feature stays off. **Do not set `panvk_enable_gs_xfb` on the RG DS.** It would advertise
  geometry shaders that the Bifrost path cannot run.
- Merged since 2026-11-26: descriptor buffers for v9 and newer (!46245), and nothing for Bifrost.
- Open merge requests: Bifrost v7 without the opt-in variable (!46783, draft, tested on an RK3566 with a G52),
  64-bit atomics on Bifrost (!43648, draft). The following are v10 and newer only: transform feedback (!43359),
  clip distance (!40343), cull distance (!43156) and multi-draw (!40116). Older drafts: geometry shaders (!38401),
  descriptor indexing (!34702) and `shader_viewport_index_layer` (!34252).

### The options

| # | Option | Closes | Work | Evidence |
| --- | --- | --- | --- | --- |
| 1 | Build Sarek with `enable_d3d10=true` and `enable_d3d8=true`, add DXVK's `__cdecl` patch (Armada's copy), ship `d3d10core` in the split | G2, G3 | **Done** 2026-11-30 | Armada's build. Sarek 1.14.1 fixed a `d3d10core` crash that hit every D3D10 game (`924803b`) |
| 2 | Make `DUODECK_D3D11=sarek` the default | G1 | **Done** 2026-11-30 | [games.md](games.md#per-direct3d-version-duodeck_d3d11) |
| 3 | Sarek patch: do not crash when the GPU lacks a stage. When a hull, domain or geometry shader (or stream output) is bound and the device lacks it, skip the draw and warn once | G5 to G7 become missing effects instead of crashes | 1 to 2 weeks with game tests | DREDGE crashed this way inside Sarek's own blits. Sarek's README accepts Mali fixes that leave other GPUs alone |
| 4 | Offer Armada Proton as a component base (GitHub publishes the SHA-256, 631 MB), or build DuoDeck's own Proton from Armada's `build.sh` | G4. Its Sarek also covers G2 and G3 | Small for the component. A Proton build is a few days of CI work | [armada-proton v11.0-20261123-1](https://github.com/armada-os/armada-proton/releases). It would choose Sarek for D3D9 too, because PanVK v7 lacks `descriptorIndexing`, and it lacks DuoDeck's blit patch |
| 5 | PanVK Bifrost: clip and cull distance, by porting the fragment-shader lowering of !40343, or the one Panfrost OpenGL already uses on Bifrost | G8 (part) | 2 to 4 weeks | !40343 is a NIR pass plus a fragment prolog, gated to v10 and newer |
| 6 | PanVK Bifrost: geometry shaders and transform feedback, a job-manager launch for the shared `src/poly` emulation (compute jobs ahead of the vertex and tiler jobs) | G5, G6 | Weeks to months, plus conformance tests and upstream review | !44118 (CSF only). No Bifrost work exists |
| 7 | PanVK Bifrost: tessellation through `src/poly`, after option 6 | G7 | Months | `src/poly` handles tessellation for Asahi. PanVK has CSF plumbing only |
| 8 | Panfrost OpenGL: emulated geometry shaders for OpenGL 3.2 and 3.3, which also gives WineD3D shader model 4 | G9. WineD3D also needs `multiViewport` and stream output before it reaches feature level 10 | Months | No merge request exists. Asahi did this with the same `src/poly` code |
| 9 | Vulkan wrapper layer that reports missing features, so DXVK 2.x and 3.x accept the GPU (as leegao's `bionic-vulkan-wrapper` does for Mali on Android) | Newer DXVK only. Not G5 to G10 | 1 to 2 months to make it safe | The wrapper only claims `geometryShader`, `multiViewport`, clip and cull distance, `fillModeNonSolid` and transform feedback, and decodes BCn textures. It does nothing about `descriptorIndexing`, `nullDescriptor` or `robustBufferAccess2`. A Linux layer would have to substitute dummy descriptors itself. The repository has **no licence** (V), so its code cannot be reused |
| 10 | Mali proprietary driver | Nothing | Not usable | ROCKNIX's Linux `libmali` g29p1 for the G52 has Vulkan and advertises `VK_EXT_robustness2` with `nullDescriptor`, but its shader compiler crashes when a pipeline uses null descriptors (V, Azahar 2127.0 on the RG DS under ROCKNIX; [azahar#2868](https://github.com/azahar-emu/azahar/pull/2868) blocks the extension on that driver and older). Rockchip's own `libmali-bifrost-g52-g24p0` (release 10, June 2025) has no `vk*` exports at all (V, symbol table). Either one needs the out-of-tree `mali_kbase` kernel driver (GPL-2.0, not in kernel 7.2) instead of Panfrost and has no desktop OpenGL, which Steam, gamescope and FEX's GL pass-through use. ARM's EULA allows redistribution with the licence text |
| 12 | mali-panvk built for Linux as a `mesa` component ([3b](#3b-jimvulkanmali-panvk)) | G5 to G8, maybe G9 | Days to 2 weeks to learn whether it works | Bifrost code exists and is MIT, but it is only tested on Android kbase |
| 11 | D3D12 | G10 | Not realistic on Bifrost | Needs options 6 and 7 plus descriptor indexing, `nullDescriptor` and robustness2 for v7 |

## 3b. JimVulkan/mali-panvk

[github.com/JimVulkan/mali-panvk](https://github.com/JimVulkan/mali-panvk), at `58f2c55` (2026-11-04). This is a
copy of part of Mesa's tree, built for Android phones on Arm's own kernel driver (`mali_kbase`, `/dev/mali0`).

**What it has on Bifrost v7** (V, `panvk_vX_physical_device.c`). For each feature, how it is done:

| Feature | On v7 | How |
| --- | --- | --- |
| Geometry shaders | yes | A geometry shader becomes a compute job placed between the vertex job and the tiler job (`panvk_nir_lower_gs.c`, 1,295 lines, new). Memory is reserved for the most output each primitive can produce. Indirect draws stop at 4,096 input primitives; primitives past that are dropped |
| Transform feedback, geometry streams, its queries | yes | Captured from the geometry shader emulation (`jm/panvk_vX_cmd_draw.c`) |
| Tessellation | yes | Compute jobs; `libpan/tess.cl` (new) plus Mesa's `src/poly` |
| Clip and cull distance | yes | Discards in the fragment shader (`panvk_nir_lower_clip_cull_fs`) |
| `multiViewport` | yes | Viewport index from the geometry shader, applied in the fragment shader (`panvk_nir_lower_viewport_scissor_fs`) |
| `fillModeNonSolid`, `pipelineStatisticsQuery` | yes | Vertex shader variants; statistics counted on the CPU |
| `robustBufferAccess2`, `robustImageAccess2`, `nullDescriptor` | yes | Descriptor and lowering changes |
| `multiDrawIndirect`, `vertexPipelineStoresAndAtomics` | yes | |
| BC4 to BC7 textures (the G52 decodes BC1 to BC3) | emulated | `panvk_bc_emu.c` |
| Descriptor indexing and update-after-bind | **no** | Still `PAN_ARCH >= 9` |
| `depthBounds`, `variableMultisampleRate`, `shaderFloat64` | no | |

That covers every feature Sarek can use except depth bounds. DXVK 2.x and 3.x would still refuse Bifrost: they need
descriptor indexing. For Direct3D 12 on Bifrost, the README offers only Wine's own vkd3d at feature level 11_0.

**How complete and tested.** Its own claims, none checked here:
- The README says it was tested on a Mali-G76, a G72 and a G52 (Helio P65), and that Direct3D 9 to 11 run through
  DXVK and OpenGL through zink.
- There are no conformance results and no tests in the tree. Mesa's compiler tests were left out.
- The history is 11 commits with no per-feature changes. Each update is a whole-tree drop with a one-line summary.
- Of the 30 issues, 27 are open: DX11 black screens and freezes, Bifrost crashes in 32-bit, memory use, device
  reboots.
- The code ships workarounds instead of root causes. One example: "a multi-component store_global does NOT reach
  memory here", so every value is written one 32-bit word at a time. Debug globals are left in the geometry shader
  lowering.

Treat it as working prototype code, not as tested driver code.

**Licence.** MIT (V). The top-level `LICENSE` is MIT, the new files carry `SPDX-License-Identifier: MIT` and
"Copyright 2026 XclipseTools", and the Mesa files keep their own headers. Using it in a DuoDeck component is fine.
For upstreaming to Mesa, it is unclear who wrote which part: the files say XclipseTools, the commits say JimVulkan
and Alphahh1998. One comment says the code reproduces the vendor driver's emulation. The related
[zenithblue-oss/panvk-kbase-android](https://github.com/zenithblue-oss/panvk-kbase-android) has **no licence**
(V), so read it only.

**How much is portable to Linux** (V for the measurements, A for the conclusions):
- The base is Mesa main from about 2026-10-15. The tree with the fewest differences is `e5b5cbcf`: 58 changed and
  6 new files, about 9,200 changed lines in `src/panfrost/vulkan`, and about 1,200 in the compiler, `lib`,
  `libpan` and `genxml`. `src/poly` is unchanged.
- The kernel abstraction is kept. `pan_kmod` still selects a backend, and `panfrost_kmod.c` is byte-identical to
  Mesa's.
- The tree includes Mesa's X11 and Wayland WSI, and `meson.options` still offers `x11` and `wayland`. The Linux
  arm64 build works, but needs Mesa's `src/x11`, `src/loader` and part of `include/` put back (see 3c).
- The feature code (the lowerings, the job-chain changes in the draw path, BC emulation) doesn't depend on kbase.
  The kbase-specific parts are few:
  - memory allocated with kbase's `BASE_MEM_COHERENT_LOCAL`, without which the emulation read stale data;
  - per-device tiler, tessellation and poly heaps;
  - Android gralloc.
- The cache-flush jobs the coherence flag replaced are still in the code behind `PANVK_FLUSH_JOBS=1`. Panfrost's
  kernel driver has no such flag, so those jobs are the likely first fix on Linux.
- Upstreaming to Mesa would mean a rewrite. Mesa main emulates geometry shaders through `src/poly` (!44118), and
  this code is a second, separate implementation. Months of review work at least.

## 3c. mali-panvk on the RG DS (measured 2026-12-01)

Built and tested as option 12 asked: `58f2c55`, Linux arm64, Panfrost's kernel driver, Vulkan only, installed
beside the system Mesa in `/opt/mesa-mpanvk` and chosen per program with `VK_DRIVER_FILES`/`VK_ICD_FILENAMES`
(plus `PRESSURE_VESSEL_FILESYSTEMS_RO=/opt/mesa-mpanvk` for games in the Steam runtime). All V unless marked.

**Build.** `components/mesa/build-mali-panvk.sh`, in the same `duodeck-alarm-base` container as
`components/mesa/build.sh`. The fork removed Mesa's `src/x11`, `src/loader` and some of `include/`, so the X11
WSI did not build; the script copies them unchanged from Mesa `e5b5cbcf` (the fork's base). No mali-panvk source
was changed. The tarball carries `LICENSE`, `THIRD_PARTY_NOTICES.md` and a `SOURCE` file with the repository,
commit and authorship (see 3b). The device reports itself as `PanVK-G52 MC1`, Mesa `27.0.0-devel (git-58f2c55854)`.

**Features on the G52** (`vulkaninfo`, against the system PanVK 26.3.1). mali-panvk adds `geometryShader`,
`tessellationShader`, `transformFeedback` (with queries, draw and `geometryStreams`, 4 streams),
`shaderClipDistance`, `shaderCullDistance`, `multiViewport`, `multiDrawIndirect`, `fillModeNonSolid`,
`pipelineStatisticsQuery`, `vertexPipelineStoresAndAtomics`, `alphaToOne`, `VK_EXT_transform_feedback` and
`VK_EXT/KHR_robustness2` (`nullDescriptor`, robust buffer and image access 2). It removes nothing. Still missing:
`descriptorIndexing`, `depthBounds`, `shaderFloat64`, `variableMultisampleRate`, `customBorderColors`. So DXVK 2.x
stays out, and Sarek remains the D3D9-11 layer.

**Geometry shader and stream output** (`tools/vk-gsxfb`, a new native Vulkan test). Four cases: points expanded
to squares by a geometry shader (read back per pixel), vertex-shader transform feedback with the primitives-written
query, geometry-shader strips captured as triangles in Vulkan's vertex order, and two geometry streams to two
buffers. All four pass on mali-panvk, with and without `PANVK_FLUSH_JOBS=1`, and over 200 repeats. The system
PanVK has none of the features. So the memory-coherence worry from 3b did not show up on Panfrost's kernel driver:
the default (no flush jobs) is correct here.

**d3dtest programs through Sarek 1.14.1** (same Sarek component, same prefix; 15 s each; average fps):

| Program | System PanVK | mali-panvk | Image |
| --- | --- | --- | --- |
| x64 D3D9 | 38.5 | 37.0 (median of 7: 35.2 to 38.0) | identical |
| x64 D3D10 | 42.1 | 40.7 | identical |
| x64 D3D11 | 41.9, 41.1 | 40.3, 40.0 | identical |
| x86 D3D9 | 39.5 | 37.5 | identical |
| x86 D3D11 | 42.2 | 41.1 | identical |

"Identical" means the same CRC32 of the read-back frame. mali-panvk is 2 to 4 % slower on scenes that use none of
its new features. One of 8 x64 D3D9 runs on mali-panvk stalled after device creation and was killed by the
timeout: no GPU fault or reset in `dmesg`, SSH kept answering, and the next runs on both drivers worked. It did not
come back in 6 repeats; cause unknown.

**Games, menus only** (no input; save files hashed before and after each run: unchanged in every run; launch
options put back). Both games ran on the DREDGE agent's Sarek build (gcc x86, `d3d10core`, `d3d8`), the session
default since 2026-11-30. The renderer line in `Player.log` confirms the driver each time.

| Game | System PanVK | mali-panvk |
| --- | --- | --- |
| BALLxPIT, main menu at 5 min | 12.6 fps | 10.5 fps; menu looks the same |
| DREDGE, main menu | reaches it in under 4 min, 5.6 fps; 2 of 2 runs | **killed by the kernel for memory** at about 4 min while loading, 2 of 2 runs (`Out of memory: Killed process ... DREDGE.exe`). A first, shorter run ended at 4 min still loading |

Memory during DREDGE's load (per-process GPU memory from the DRM `fdinfo`, sampled every 30 s): at the same
point of the load mali-panvk had 794 against 683 MB of GPU memory allocated, and 1,091 MB at 228 s against
897 MB at 216 s. The system PanVK peaked at 974 MB allocated, 476 MB resident and 825 MB process RSS, with only
about 320 MB of RAM left. A: mali-panvk's grow-on-fault heaps (128 MB indirect/poly, 64 MB tessellation per
device) and its extra varyings memory push DREDGE past what 3 GB holds; the samples are too coarse to show the
peak.

**Crashes and hangs.** No GPU fault, job timeout or reset in `dmesg` in any run. The one stall above was in user
space. mali-panvk runs logged `panfrost_gem_shrinker_scan` lines (memory pressure; the system PanVK runs did not)
— A: its extra per-device heaps (3b) cost memory on a 3 GB device.

**Verdict.** Not worth shipping as a per-game option yet.
- It works on Panfrost's kernel driver: it builds, it exposes geometry shaders, transform feedback, tessellation
  and clip/cull distance on the G52, its geometry shader and stream-output results are correct, and D3D9-11
  output is identical to the system PanVK.
- It gains nothing for the games tested so far (neither needs those features) and costs 2 to 4 % in the test
  programs, 17 % in BALLxPIT's menu, and DREDGE no longer fits in memory.
- Next, in this order: find a game DuoDeck wants that fails only for missing geometry shaders or stream output,
  and measure it on mali-panvk; measure the memory against heap sizes (`PANVK_POLY_HEAP_SIZE`,
  `PANVK_TESS_HEAP_SIZE`) before any shipping decision. Until such a game exists, option 3 (Sarek skips
  unsupported stages) is the cheaper fix.

## Ranked: compatibility gained per unit of work, then speed

| Rank | Option | Why this place |
| --- | --- | --- |
| Done | 1 and 2 | 2026-11-30 |
| Done | 12: mali-panvk built and measured (3c) | 2026-12-01. Works on Panfrost's kernel driver, correct, but slower and DREDGE runs out of memory. Kept unshipped until a game needs it |
| 1 | 3 (Sarek skips unsupported stages) | 1 to 2 weeks. Works with the system PanVK; cheaper than shipping mali-panvk for the games measured so far |
| 2 | 4 (Armada Proton) | Small. Fixes G4, but its effect on games is unmeasured |
| 3 | 6 and 7 rewritten as "port mali-panvk's features into a DuoDeck Mesa build, then upstream them on top of `src/poly`" | Weeks for a DuoDeck-only port, months for upstream. Working code to follow cuts the from-scratch estimate |
| 4 | 5 (clip and cull distance alone) | mali-panvk has it (3c); port that part alone if a game needs it |
| 5 | 8 (Panfrost OpenGL 3.3) | Months. Zink on mali-panvk may cover OpenGL instead (its README claims so) |
| 6 | 9 (wrapper for DXVK 2.x) | Large and risky. mali-panvk still lacks descriptor indexing, so DXVK 2.x stays out of reach either way |
| 7 | 10, 11 | Not available, or not worth the cost |

## 4. Recommendation

1. Done 2026-11-30: Sarek rebuilt with `d3d10core`, `d3d8` and the `__cdecl` patch, and `DUODECK_D3D11=sarek` made
   the default. D3D10 and D3D11 games now get the out-of-the-box result that Armada has on SM8250
   ([games.md](games.md#direct3d-10-and-11-games-dxvk-sarek)).
2. Done 2026-12-01: mali-panvk built for Linux arm64 and measured (3c). Correct on Panfrost's kernel driver, but
   slower, and DREDGE runs out of memory with it. Keep `components/mesa/build-mali-panvk.sh`; ship it as a
   per-game option only after a game that needs geometry shaders or stream output works on it, and its memory use
   is measured against smaller heaps.
3. Write the Sarek patch that skips draws needing a missing stage. For the games measured so far it is the
   cheaper route.
4. Long-term driver plan, from step 2's results: keep a DuoDeck Mesa build carrying mali-panvk's
   features, or fund upstream work on `src/poly`. Don't spend on the Mali proprietary driver or a wrapper.

## Sources

- Armada: [repository](https://github.com/armada-os/armada) (`packages/armada-proton`, `packages/proton-cachyos`,
  `packages/mesa`, `system_files/usr/libexec/armada/device-env`), [docs](https://github.com/armada-os/armadaos.dev),
  [Armada Proton release](https://github.com/armada-os/armada-proton/releases/tag/v11.0-20261123-1)
- DXVK-Sarek: [repository](https://github.com/pythonlover02/DXVK-Sarek) at v1.14.1 (`src/d3d11/d3d11_device.cpp`,
  `src/dxvk/dxvk_adapter.cpp`); DXVK commit
  [9077e52](https://github.com/doitsujin/dxvk/commit/9077e5212d65277910ba06e810e46ee902fb5064)
- Proton-CachyOS [11.0-20261015](https://github.com/CachyOS/proton-cachyos/releases/tag/cachyos-11.0-20261015-slr)
  (pins Sarek 1.14.1 and builds it for ARM64EC)
- Mesa main `src/panfrost/vulkan/panvk_vX_physical_device.c`, `jm/` and `csf/panvk_vX_cmd_draw.c`; merge requests
  [!44118](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/44118),
  [!46783](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/46783),
  [!43359](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43359),
  [!40343](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40343),
  [!43156](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43156),
  [!38401](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/38401),
  [!34702](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/34702); Mesa 26.3.0 `src/freedreno/vulkan/tu_device.cc`
- Wine master `dlls/wined3d/glsl_shader.c` and `adapter_vk.c`; Wine commit
  [c5a96a0b](https://gitlab.winehq.org/wine/wine/-/commit/c5a96a0b6c635995718602ca0d0792833de1f46f);
  [ValveSoftware/wine](https://github.com/ValveSoftware/wine) branches `proton_11.0`, `experimental_11.0`, `bleeding-edge`
- Rockchip libmali: [JeffyCN/mirrors, branch libmali](https://github.com/JeffyCN/mirrors/tree/libmali) (Rockchip
  maintainer's mirror) and its `END_USER_LICENCE_AGREEMENT.txt`
- [JimVulkan/mali-panvk](https://github.com/JimVulkan/mali-panvk) at `58f2c55`, compared with Mesa main `e5b5cbcf`
  (2026-10-15); its [issues](https://github.com/JimVulkan/mali-panvk/issues)
- Wrappers: [leegao/bionic-vulkan-wrapper](https://github.com/leegao/bionic-vulkan-wrapper)
  (`src/vulkan/wrapper/wrapper_physical_device.c`), [Vortek internals](https://dev.to/possiblyquestionable/vortek-internals-part-2-driver-specific-workarounds-2d8l)
