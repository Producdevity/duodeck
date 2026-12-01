# Windows-game compatibility against Armada

DuoDeck's Windows-game support compared with [Armada](https://github.com/armada-os/armada) (`d6bf03d`, checked
2026-11-30), the closest comparable SteamOS-style system on ARM handhelds, and the GPU features the Mali-G52 lacks.
**V** = verified (source read, binary inspected or measured on the RG DS), **A** = assumed.

## What Armada uses

Armada **supports no Mali or Rockchip device** (V). Every supported device is a Qualcomm SoC (SM8250, SM8550, SM8650,
SM7750, SM8750), and the repository has no Panfrost, PanVK or mali_kbase driver. The closest match to the RG DS is
Armada's weakest GPU, the Adreno 650 (SM8250), which is the baseline here.

| Part | Armada | DuoDeck |
| --- | --- | --- |
| GPU driver | Turnip and freedreno, from Fedora's Mesa 26.3.0 with 15 patches, nearly all for Adreno (V) | PanVK and Panfrost, Mesa 26.3.1 (V) |
| OpenGL | freedreno, OpenGL 4.6 on Adreno 6xx and 7xx (A) | Panfrost: OpenGL 3.1, GLSL 1.40, GLES 3.1 (V, `eglinfo` on the RG DS) |
| Proton | Proton-CachyOS 11.0 ARM64 on SM8250; Valve's Proton 11 ARM64, Experimental or CachyOS on the others. Also Armada Proton, Valve's Experimental 11.0-20261123b with 3 patches (V) | Valve's Proton 11.0 ARM64. GE-Proton 11-14 through components (V) |
| Direct3D 8 to 11 | DXVK 3.1.1+. When the GPU lacks `descriptorIndexing` or `storageBuffer8BitAccess`, Proton switches the whole prefix to DXVK-Sarek on its own. Adreno 650 lacks `storageBuffer8BitAccess`, so SM8250 always runs Sarek (V) | D3D8 and D3D9 on WineD3D (OpenGL 3.1), D3D10 and D3D11 on Sarek 1.14.1, chosen by the Direct3D version a game loads (`DUODECK_D3D11=sarek`, the default) (V) |
| Sarek build | 1.14.1 plus a README commit. i386, x86-64 and ARM64EC, with `d3d10core`, `d3d8` and (i386 only) `ddraw`. One patch: DXVK's `__cdecl` fix for `__wine_dbg_output` (V) | 1.14.1: i386 and x86-64 with mingw-w64 gcc, ARM64EC with llvm-mingw, with `d3d10core` and `d3d8`, without `ddraw`. Two patches: no geometry shader in Sarek's own blit passes, and the `__cdecl` fix (V) |
| Direct3D 12 | VKD3D-Proton 3.1+ on Adreno 7xx (A). On SM8250 whether it still starts with Sarek's `dxgi` is unknown | None (VKD3D-Proton refuses the GPU, see [components](components.md)) |
| Wine patch | Upstream fix for `GetNativeSystemInfo()` in an x86-64 process on ARM64 (Wine `c5a96a0b`), missing from Valve's `proton_11.0`, `experimental_11.0` and `bleeding-edge` (V) | Not present (V) |
| x86 Linux games | FEX with Vulkan, GL and drm thunks on by default, plus an x86 Turnip | FEX with an x86 Mesa that has Panfrost only ([games.md](games.md#linux-games-x86)) |

Turnip's features on Adreno 650 (Mesa 26.3.0 `tu_device.cc`, V): geometry and tessellation shaders, transform feedback,
`multiViewport`, clip and cull distance, `fillModeNonSolid`, `depthBounds`, `multiDrawIndirect`, descriptor indexing,
`nullDescriptor` and `robustBufferAccess2`. It lacks only `storageBuffer8BitAccess`. **On Adreno 650, Sarek runs with
every feature it can use. On the Mali-G52 it runs without most of them.**

## What Armada runs that DuoDeck can't

| Gap | Cause |
| --- | --- |
| Games that query the native CPU (some x64 launchers and installers) | Wine bug fixed upstream, not in Valve's Proton (V). Which games it affects is not known |
| D3D10 and D3D11 geometry shaders | PanVK on Bifrost has none. The compiler crashes on `load_per_vertex_input` (V, DREDGE) |
| D3D10 and D3D11 stream output | No `VK_EXT_transform_feedback` on Bifrost (V). Sarek refuses `CreateGeometryShaderWithStreamOutput` (V, `d3d11_device.cpp:803`) |
| D3D11 tessellation (hull and domain shaders) | `tessellationShader = false` on every Mali (V). Sarek still reports feature level 11_1, so the game creates these shaders and then fails at draw time (A) |
| Clip and cull distance, several viewports, wireframe, depth bounds | Gated off for arch < 10 in Mesa main (V). Effects range from wrong pictures to compiler failures (A) |
| Windows and Linux OpenGL games that need OpenGL 3.2 or newer | Panfrost on Bifrost stops at OpenGL 3.1 because it has no geometry shaders (V) |
| Direct3D 12 | Needs real descriptor indexing, `nullDescriptor` and robustness2 on Bifrost, plus DXVK 2.x's `dxgi` (V for the missing features) |

Why WineD3D stops at feature level 9_3: its OpenGL renderer needs GLSL 1.50 for shader model 4
(`shader_glsl_get_shader_model`, Wine master, V). Panfrost offers GLSL 1.40, so WineD3D runs at shader model 3 and
rejects a shader model 4 vertex shader with `E_INVALIDARG`. Its Vulkan renderer does no better: feature level 10 needs
`geometryShader`, `multiViewport`, `pipelineStatisticsQuery` and clip and cull distance (`adapter_vk.c`, V). Zink cannot
help either: OpenGL 3.2 needs geometry shaders, so Zink on PanVK would also stop at 3.1 (A).

## Upstream state and other drivers

Mesa main, rechecked 2026-11-30 (V):

- On all GPUs `geometryShader` depends on the driconf option `panvk_enable_gs_xfb`, and `tessellationShader` is always
  false. Bifrost's job-manager draw path (`jm/panvk_vX_cmd_draw.c`) has no geometry shader launch, so **do not set
  `panvk_enable_gs_xfb` on the RG DS**: it would advertise geometry shaders the Bifrost path cannot run.
- Open merge requests: Bifrost v7 without the opt-in variable (!46783, draft, tested on an RK3566 with a G52) and 64-bit
  atomics on Bifrost (!43648, draft). Transform feedback (!43359), clip distance (!40343), cull distance (!43156) and
  multi-draw (!40116) are v10 and newer only. Older drafts: geometry shaders (!38401), descriptor indexing (!34702),
  `shader_viewport_index_layer` (!34252).

Mali proprietary driver: not usable. ROCKNIX's `libmali` g29p1 for the G52 has Vulkan and advertises
`VK_EXT_robustness2` with `nullDescriptor`, but its shader compiler crashes when a pipeline uses null descriptors (V,
Azahar on the RG DS under ROCKNIX; [azahar#2868](https://github.com/azahar-emu/azahar/pull/2868)). Rockchip's own
`libmali-bifrost-g52-g24p0` (release 10, June 2025) has no `vk*` exports at all (V). Either one needs the out-of-tree
`mali_kbase` kernel driver (GPL-2.0, not in kernel 7.2) instead of Panfrost and has no desktop OpenGL, which Steam,
gamescope and FEX's GL pass-through use.

Vulkan wrapper layers that report missing features (as leegao's `bionic-vulkan-wrapper` does for Mali on Android) would
only let newer DXVK accept the GPU. The wrapper does nothing about `descriptorIndexing`, `nullDescriptor` or
`robustBufferAccess2`, and its repository has **no licence** (V), so its code cannot be reused.

## JimVulkan/mali-panvk

[github.com/JimVulkan/mali-panvk](https://github.com/JimVulkan/mali-panvk), at `58f2c55` (2026-11-04): a copy of part of
Mesa's tree, built for Android phones on Arm's own kernel driver (`mali_kbase`, `/dev/mali0`). Licence: MIT (V; new files
carry `SPDX-License-Identifier: MIT` and "Copyright 2026 XclipseTools", Mesa files keep their headers). Who wrote which
part is unclear (the files say XclipseTools, the commits say JimVulkan and Alphahh1998). The related
[zenithblue-oss/panvk-kbase-android](https://github.com/zenithblue-oss/panvk-kbase-android) has **no licence** (V): read
only.

What it has on Bifrost v7 (V, `panvk_vX_physical_device.c`):

| Feature | On v7 | How |
| --- | --- | --- |
| Geometry shaders | yes | A compute job between the vertex job and the tiler job (`panvk_nir_lower_gs.c`, 1,295 lines, new). Memory is reserved for the most output each primitive can produce; indirect draws stop at 4,096 input primitives |
| Transform feedback, geometry streams, its queries | yes | Captured from the geometry shader emulation |
| Tessellation | yes | Compute jobs; `libpan/tess.cl` (new) plus Mesa's `src/poly` |
| Clip and cull distance, `multiViewport` | yes | Discards and viewport index applied in the fragment shader |
| `fillModeNonSolid`, `pipelineStatisticsQuery` | yes | Vertex shader variants; statistics counted on the CPU |
| `robustBufferAccess2`, `robustImageAccess2`, `nullDescriptor` | yes | Descriptor and lowering changes |
| BC4 to BC7 textures (the G52 decodes BC1 to BC3) | emulated | `panvk_bc_emu.c` |
| Descriptor indexing and update-after-bind | **no** | Still `PAN_ARCH >= 9` |
| `depthBounds`, `variableMultisampleRate`, `shaderFloat64` | no | |

That covers every feature Sarek can use except depth bounds. DXVK 2.x and 3.x would still refuse Bifrost because they
need descriptor indexing.

Its own claims, none checked here: tested on a Mali-G76, a G72 and a G52 (Helio P65), with Direct3D 9 to 11 through DXVK
and OpenGL through zink. There are no conformance results or tests in the tree, the history is 11 whole-tree drops, and 27
of its 30 issues are open (DX11 black screens and freezes, Bifrost crashes in 32-bit, memory use, device reboots). It
ships workarounds instead of root causes ("a multi-component store_global does NOT reach memory here", so every value is
written one 32-bit word at a time). Treat it as working prototype code.

Portability to Linux: the base is Mesa main from about 2026-10-15 (closest tree `e5b5cbcf`: 58 changed and 6 new files,
about 9,200 changed lines in `src/panfrost/vulkan`, about 1,200 in the compiler, `lib`, `libpan` and `genxml`). The kernel
abstraction is kept (`panfrost_kmod.c` is byte-identical to Mesa's), and the feature code does not depend on kbase. The
kbase-specific parts are memory allocated with `BASE_MEM_COHERENT_LOCAL`, per-device tiler, tessellation and poly heaps,
and Android gralloc. The cache-flush jobs the coherence flag replaced are still in the code behind `PANVK_FLUSH_JOBS=1`.
Upstreaming to Mesa would mean a rewrite, because Mesa main emulates geometry shaders through `src/poly` (!44118).

### Measured on the RG DS

`58f2c55` built for Linux arm64 (`components/mesa/build-mali-panvk.sh`, Vulkan only), installed beside the system Mesa in
`/opt/mesa-mpanvk` and chosen per program with `VK_DRIVER_FILES`/`VK_ICD_FILENAMES` (plus
`PRESSURE_VESSEL_FILESYSTEMS_RO=/opt/mesa-mpanvk` for games in the Steam runtime). The fork removed Mesa's `src/x11`,
`src/loader` and some of `include/`, so the script copies them unchanged from Mesa `e5b5cbcf`; no mali-panvk source was
changed. The device reports `PanVK-G52 MC1`, Mesa `27.0.0-devel (git-58f2c55854)`. All V.

- **Features** (`vulkaninfo`, against the system PanVK 26.3.1): it adds `geometryShader`, `tessellationShader`,
  `transformFeedback` (with queries, draw and 4 `geometryStreams`), `shaderClipDistance`, `shaderCullDistance`,
  `multiViewport`, `multiDrawIndirect`, `fillModeNonSolid`, `pipelineStatisticsQuery`, `vertexPipelineStoresAndAtomics`,
  `alphaToOne`, `VK_EXT_transform_feedback` and `VK_EXT/KHR_robustness2`, and removes nothing. Still missing:
  `descriptorIndexing`, `depthBounds`, `shaderFloat64`, `variableMultisampleRate`, `customBorderColors`.
- **Correctness.** `tools/vk-gsxfb` (points expanded by a geometry shader, vertex-shader transform feedback with the
  primitives-written query, geometry-shader strips captured as triangles, two geometry streams) passes on mali-panvk with
  and without `PANVK_FLUSH_JOBS=1` and over 200 repeats; the system PanVK has none of the features. The memory-coherence
  worry did not show up on Panfrost's kernel driver. D3D9 to D3D11 test programs through Sarek give the same CRC32 of the
  read-back frame as the system PanVK. No GPU fault, job timeout or reset in `dmesg` in any run.
- **Speed** (`d3dtest` programs through Sarek 1.14.1, average fps, system PanVK / mali-panvk): x64 D3D9 38.5 / 37.0, x64
  D3D10 42.1 / 40.7, x64 D3D11 41.9, 41.1 / 40.3, 40.0, x86 D3D9 39.5 / 37.5, x86 D3D11 42.2 / 41.1: 2 to 4 % slower on
  scenes that use none of its new features. One of 8 x64 D3D9 runs on mali-panvk stalled after device creation (user
  space; did not return in 6 repeats; cause unknown). BALLxPIT's main menu: 12.6 fps on the system PanVK, 10.5 fps on
  mali-panvk.
- **Memory.** DREDGE reaches its main menu on the system PanVK in under 4 minutes (5.6 fps, 2 of 2 runs) and is **killed by
  the kernel for memory** at about 4 minutes of loading on mali-panvk (2 of 2 runs). At the same point of the load
  mali-panvk had 794 against 683 MB of GPU memory allocated, and its runs logged `panfrost_gem_shrinker_scan` lines. A:
  its grow-on-fault heaps (128 MB indirect/poly, 64 MB tessellation per device) and extra varyings memory push DREDGE past
  what 3 GB holds.

Result: it works on Panfrost's kernel driver and exposes the missing stages correctly, but it gains nothing for the games
tested (neither needs them) and costs speed and memory, so it is not shipped.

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
  [!34702](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/34702); Mesa 26.3.0
  `src/freedreno/vulkan/tu_device.cc`
- Wine master `dlls/wined3d/glsl_shader.c` and `adapter_vk.c`; Wine commit
  [c5a96a0b](https://gitlab.winehq.org/wine/wine/-/commit/c5a96a0b6c635995718602ca0d0792833de1f46f);
  [ValveSoftware/wine](https://github.com/ValveSoftware/wine) branches `proton_11.0`, `experimental_11.0`, `bleeding-edge`
- Rockchip libmali: [JeffyCN/mirrors, branch libmali](https://github.com/JeffyCN/mirrors/tree/libmali)
- [JimVulkan/mali-panvk](https://github.com/JimVulkan/mali-panvk) at `58f2c55`, compared with Mesa main `e5b5cbcf`
  (2026-10-15); its [issues](https://github.com/JimVulkan/mali-panvk/issues)
- Wrappers: [leegao/bionic-vulkan-wrapper](https://github.com/leegao/bionic-vulkan-wrapper),
  [Vortek internals](https://dev.to/possiblyquestionable/vortek-internals-part-2-driver-specific-workarounds-2d8l)
