# Windows-game compatibility against Armada

DuoDeck's Windows-game support compared with [Armada](https://github.com/armada-os/armada) (`d6bf03d`, checked
2026-11-30), the closest SteamOS-style system on ARM handhelds, and the GPU features the Mali-G52 lacks. **V** =
verified (source read, binary inspected or measured on the RG DS), **A** = assumed.

## What Armada uses

Armada supports no Mali or Rockchip device (V): every supported device is a Qualcomm SoC, and the repository has no
Panfrost, PanVK or mali_kbase driver. The closest match to the RG DS is its weakest GPU, the Adreno 650 (SM8250).

| Part | Armada | DuoDeck |
| --- | --- | --- |
| GPU driver | Turnip and freedreno, Fedora's Mesa 26.3.0 with 15 patches, nearly all for Adreno (V) | PanVK and Panfrost, Mesa 26.3.1 (V) |
| OpenGL | freedreno, 4.6 on Adreno 6xx and 7xx (A) | Panfrost: OpenGL 3.1, GLSL 1.40, GLES 3.1 (V) |
| Proton | Proton-CachyOS 11.0 ARM64 on SM8250; Valve's Proton 11 ARM64, Experimental or CachyOS elsewhere; Armada Proton (Valve's Experimental 11.0-20261123b with 3 patches) (V) | DuoDeck's Proton (Valve's 11.0-3 with 4 patches, `packages/duodeck-proton`), mapped to Windows-only games; Valve's Proton 11.0 ARM64 and GE-Proton 11-14 through components (V) |
| Direct3D 8 to 11 | DXVK 3.1.1+. Proton switches the whole prefix to DXVK-Sarek when the GPU lacks `descriptorIndexing` or `storageBuffer8BitAccess`; Adreno 650 lacks the latter, so SM8250 always runs Sarek (V) | D3D8 and D3D9 on WineD3D (OpenGL 3.1), D3D10 and D3D11 on Sarek 1.14.1, through `PROTON_USE_WINED3D9=1`, the default of DuoDeck's Proton (V) |
| Sarek build | 1.14.1 plus a README commit; i386, x86-64, ARM64EC with `d3d10core`, `d3d8` and (i386 only) `ddraw`; one patch (`__cdecl` for `__wine_dbg_output`) (V) | 1.14.1: i386 and x86-64 with mingw-w64 gcc, ARM64EC with llvm-mingw, with `d3d10core` and `d3d8`, no `ddraw`; two patches: no geometry shader in Sarek's own blit passes, and the `__cdecl` fix (V) |
| Direct3D 12 | VKD3D-Proton 3.1+ on Adreno 7xx (A); unknown on SM8250 with Sarek's `dxgi` | None (VKD3D-Proton refuses the GPU, see [components](components.md)) |
| Wine patch | Upstream `GetNativeSystemInfo()` fix for x86-64 processes on ARM64 (Wine `c5a96a0b`), missing from Valve's `proton_11.0`, `experimental_11.0`, `bleeding-edge` (V) | Not present (V) |
| x86 Linux games | FEX with Vulkan, GL and drm thunks, plus an x86 Turnip | FEX with an x86 Mesa that has Panfrost only ([games.md](games.md#linux-games-x86)) |

On Adreno 650, Turnip offers every feature Sarek can use (geometry and tessellation shaders, transform feedback,
`multiViewport`, clip and cull distance, `fillModeNonSolid`, `depthBounds`, `multiDrawIndirect`, descriptor indexing,
`nullDescriptor`, `robustBufferAccess2`; only `storageBuffer8BitAccess` is missing, V). On the Mali-G52 Sarek runs
without most of them.

## What Armada runs that DuoDeck can't

| Gap | Cause |
| --- | --- |
| Games that query the native CPU (some x64 launchers and installers) | Wine bug fixed upstream, not in Valve's Proton (V). Affected games not known |
| D3D10 and D3D11 geometry shaders | PanVK on Bifrost has none; the compiler crashes on `load_per_vertex_input` (V, DREDGE) |
| D3D10 and D3D11 stream output | No `VK_EXT_transform_feedback` on Bifrost (V); Sarek refuses `CreateGeometryShaderWithStreamOutput` (V) |
| D3D11 tessellation | `tessellationShader = false` on every Mali (V). Sarek still reports feature level 11_1, so a game creates these shaders and fails at draw time (A) |
| Clip and cull distance, several viewports, wireframe, depth bounds | Gated off for arch < 10 in Mesa main (V); effects range from wrong pictures to compiler failures (A) |
| OpenGL 3.2 or newer games (Windows and Linux) | Panfrost on Bifrost stops at 3.1 (no geometry shaders) (V) |
| Direct3D 12 | Needs real descriptor indexing, `nullDescriptor`, robustness2 on Bifrost and DXVK 2.x's `dxgi` (V for the missing features) |

WineD3D stops at feature level 9_3 because its OpenGL renderer needs GLSL 1.50 for shader model 4 and Panfrost offers
1.40, so it rejects a shader model 4 vertex shader with `E_INVALIDARG`. Its Vulkan renderer needs `geometryShader`,
`multiViewport`, `pipelineStatisticsQuery` and clip/cull distance for feature level 10 (V). Zink on PanVK would also stop
at GL 3.1 (A).

## Upstream state and other drivers

Mesa main, rechecked 2026-11-30 (V):

- Experimental geometry shaders (compute-shader emulation through `src/poly`, !44118, merged 2026-11-17) stay off unless
  the driconf option `panvk_enable_gs_xfb` is set, on all GPUs, and `tessellationShader` is always false. Bifrost's job-manager draw path has no geometry shader launch, so **do not set `panvk_enable_gs_xfb` on the RG
  DS**: it would advertise geometry shaders the path cannot run.
- Open drafts: Bifrost v7 without the opt-in variable (!46783, tested on an RK3566 G52), 64-bit atomics on Bifrost
  (!43648), geometry shaders (!38401), descriptor indexing (!34702), `shader_viewport_index_layer` (!34252). Transform
  feedback (!43359), clip distance (!40343), cull distance (!43156) and multi-draw (!40116) cover v10 and newer only.

Mali proprietary driver: not usable. ROCKNIX's `libmali` g29p1 has Vulkan and `VK_EXT_robustness2` with
`nullDescriptor`, but its shader compiler crashes on pipelines using null descriptors (V;
[azahar#2868](https://github.com/azahar-emu/azahar/pull/2868)). Rockchip's `libmali-bifrost-g52-g24p0` has no `vk*`
exports (V). Both need the out-of-tree `mali_kbase` driver (not in kernel 7.2) instead of Panfrost and have no desktop
OpenGL, which Steam, gamescope and FEX's GL pass-through use.

Vulkan wrapper layers that report missing features (leegao's `bionic-vulkan-wrapper` on Android) would only let newer
DXVK accept the GPU, do nothing about `descriptorIndexing`, `nullDescriptor` or `robustBufferAccess2`, and the
repository has no licence (V), so its code cannot be reused.

## JimVulkan/mali-panvk

[github.com/JimVulkan/mali-panvk](https://github.com/JimVulkan/mali-panvk) at `58f2c55` (2026-11-04): part of Mesa's
tree, built for Android phones on Arm's `mali_kbase`. MIT (V; new files "Copyright 2026 XclipseTools", Mesa files keep
their headers; authorship is unclear). The related
[zenithblue-oss/panvk-kbase-android](https://github.com/zenithblue-oss/panvk-kbase-android) has no licence (V): read
only.

On Bifrost v7 it adds (V): geometry shaders (a compute job between the vertex and tiler jobs; indirect draws stop at 4,096
input primitives), transform feedback and geometry streams (captured from that emulation), tessellation (compute jobs),
clip and cull distance and `multiViewport` (applied in the fragment shader), `fillModeNonSolid`,
`pipelineStatisticsQuery`, `robustBufferAccess2`, `robustImageAccess2` and `nullDescriptor`, and emulated BC4-BC7. Still
missing: descriptor indexing and update-after-bind (still `PAN_ARCH >= 9`), `depthBounds`, `variableMultisampleRate`,
`shaderFloat64`. That covers everything Sarek can use except depth bounds; DXVK 2.x and 3.x would still refuse Bifrost.

Its own claims (tested on G76, G72 and G52 with D3D9-11 and zink) are unchecked here. There are no tests or conformance
results, the history is 11 whole-tree drops, 27 of 30 issues are open (DX11 black screens, Bifrost 32-bit crashes, memory,
device reboots), and it ships workarounds instead of root causes. Treat it as prototype code. Its feature code does not
depend on kbase (base: Mesa main of about 2026-10-15, about 9,200 changed lines in `src/panfrost/vulkan`; the kernel
abstraction is kept and `panfrost_kmod.c` is byte-identical to Mesa's), but upstreaming means a rewrite, since Mesa main
emulates geometry shaders through `src/poly` (!44118).

### Measured on the RG DS

`58f2c55` built for Linux arm64 (`components/mesa/build-mali-panvk.sh`, Vulkan only) sits beside the system Mesa in
`/opt/mesa-mpanvk` and is chosen per program with `VK_DRIVER_FILES`/`VK_ICD_FILENAMES` (plus
`PRESSURE_VESSEL_FILESYSTEMS_RO=/opt/mesa-mpanvk` for Steam-runtime games). The script copies the pieces the fork removed
(`src/x11`, `src/loader`, part of `include/`) unchanged from Mesa `e5b5cbcf`. All V:

- **Features**: it adds `geometryShader`, `tessellationShader`, `transformFeedback`, `shaderClipDistance`,
  `shaderCullDistance`, `multiViewport`, `multiDrawIndirect`, `fillModeNonSolid`, `pipelineStatisticsQuery`,
  robustness2 and more, and removes nothing. Still missing: `descriptorIndexing`, `depthBounds`, `shaderFloat64`,
  `variableMultisampleRate`, `customBorderColors`.
- **Correctness**: `tools/vk-gsxfb` passes (with and without `PANVK_FLUSH_JOBS=1`, over 200 repeats; system PanVK has none
  of the features). D3D9-D3D11 test programs through Sarek give the same frame CRC32 as system PanVK. No GPU fault,
  timeout or reset.
- **Speed**: 2-4 % slower than system PanVK on scenes using none of the new features (x64 D3D9 38.5 against 37.0 fps).
  BALLxPIT's main menu 12.6 fps system, 10.5 fps mali-panvk.
- **Memory**: DREDGE reaches its main menu on system PanVK in under 4 minutes and is killed by the kernel for memory at
  about 4 minutes on mali-panvk (2 of 2 runs each); probably its grow-on-fault heaps (A).

Result: it works on Panfrost's kernel driver and exposes the missing stages correctly, but gains nothing for the games
tested and costs speed and memory, so it is not shipped.

## Sources

- Armada ([repository](https://github.com/armada-os/armada), [docs](https://github.com/armada-os/armadaos.dev),
  [Armada Proton](https://github.com/armada-os/armada-proton/releases/tag/v11.0-20261123-1)); Proton-CachyOS
  [11.0-20261015](https://github.com/CachyOS/proton-cachyos/releases/tag/cachyos-11.0-20261015-slr)
- [DXVK-Sarek](https://github.com/pythonlover02/DXVK-Sarek) v1.14.1; DXVK commit
  [9077e52](https://github.com/doitsujin/dxvk/commit/9077e5212d65277910ba06e810e46ee902fb5064)
- Mesa main `src/panfrost/vulkan/` and merge requests
  [!44118](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/44118),
  [!46783](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/46783),
  [!43359](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43359),
  [!40343](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/40343),
  [!43156](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/43156),
  [!38401](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/38401),
  [!34702](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/34702); Mesa 26.3.0 `src/freedreno/vulkan/tu_device.cc`
- Wine `dlls/wined3d/glsl_shader.c`, `adapter_vk.c`; Wine commit
  [c5a96a0b](https://gitlab.winehq.org/wine/wine/-/commit/c5a96a0b6c635995718602ca0d0792833de1f46f);
  [ValveSoftware/wine](https://github.com/ValveSoftware/wine)
- Rockchip libmali: [JeffyCN/mirrors, branch libmali](https://github.com/JeffyCN/mirrors/tree/libmali)
- [JimVulkan/mali-panvk](https://github.com/JimVulkan/mali-panvk) at `58f2c55`;
  [leegao/bionic-vulkan-wrapper](https://github.com/leegao/bionic-vulkan-wrapper)
