# DXVK on PanVK (Mali-G52)

What DXVK needs compared with what PanVK offers on the RG DS (Mali-G52 r1, Bifrost v7).

This comes from the device's `vulkaninfo` output (Mesa 26.3.1, Vulkan 1.3.363, kernel 7.2.11-duodeck, with
`PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1`), from reading the sources, and from the test programs below.

| Build | Expected on this GPU |
| --- | --- |
| DXVK 2.7.1 and 3.1.1 | Rejects the GPU: 12 required features are missing |
| DXVK-Sarek 1.10.9 | D3D9 and D3D11 cannot create a device: `geometryShader` is mandatory |
| DXVK-Sarek 1.14.1 | Should create a device: its D3D9 and D3D11 frontends demand no optional feature. Missing features can then show up as rendering errors |

## Measured on the RG DS

`tools/build-d3dtests.sh` builds Sarek 1.14.1 and two small test programs (a D3D9 and a D3D11 version of the same
scene). They ran under Proton 11.0 (ARM64) on 2026-11-26, 30 s each, with runs of the two backends alternated:

| | WineD3D (Panfrost OpenGL) | Sarek 1.14.1, ARM64EC build |
| --- | --- | --- |
| D3D9 steady fps, 3 runs | 47.1, 47.1, 43.0 | 42.1, 42.1, 37.7 |
| D3D11 steady fps, 3 runs | fails | 40.8, 40.5, 39.6 |
| GPU faults, crashes, hangs | none | none |
| Picture compared with WineD3D | reference | 0.8 % of pixels differ by more than 2 of 255, none by more than 16 |

- Sarek creates a device on PanVK as predicted. It logs custom border colours, transform feedback, depth bounds and
  non-seamless cube maps as degraded.
- WineD3D offers D3D11 only at feature level 9_3 here, and `CreateVertexShader` then fails with `E_INVALIDARG`.
  Its OpenGL renderer needs GLSL 1.50 for shader model 4, and Panfrost offers 1.40
  ([compatibility-parity.md](compatibility-parity.md)). Games see the same (BALLxPIT, DREDGE), so D3D10 and D3D11
  games need Sarek.
- In D3D9 WineD3D is about 5 fps ahead, which is about as large as the drift between runs (the device warmed from
  60 to 68 °C). Sarek's x86-64 build was slower than its ARM64EC build (36.8 against 42 fps in D3D9).
- The scene uses no geometry shaders or stream output, and 30 s cannot show shader-compile stutter in a game.

By default DuoDeck runs D3D8 and D3D9 on WineD3D and D3D10 and D3D11 on Sarek, chosen by the Direct3D version a game
loads ([how it works](games.md#per-direct3d-version-duodeck_d3d11)).

## Features PanVK lacks here

"Gate" is the condition in Mesa 26.3.1 `panvk_vX_physical_device.c`. "Never" means 26.3.1 turns it off on every
Mali generation, so a newer Mali with PanVK would be blocked too.

| Feature | DXVK 2.7.1 / 3.1.1 | Sarek 1.10.9 | Sarek 1.14.1 | Gate |
| --- | --- | --- | --- | --- |
| `geometryShader` | required | required | optional | never |
| `multiViewport` | required | optional | optional | never |
| `shaderClipDistance`, `shaderCullDistance` | required | optional | optional | never |
| `fillModeNonSolid` | required | optional | optional | never |
| `multiDrawIndirect` | required | D3D11 level 11_0 and up | optional | arch 10+ |
| `descriptorIndexing` and 3 `descriptorBinding*` features | required | not requested | not requested | arch 9+ |
| `nullDescriptor` | required | optional | optional | arch 10+ |
| `robustBufferAccess2` | required | optional | optional | arch 11+ |
| `transformFeedback` | optional | D3D11 level 10_0 and up | optional | extension not offered |
| `tessellationShader` | optional | D3D11 level 11_0 and up | optional | never |

Sarek 1.10.9 also asks for `variableMultisampleRate` and `vertexPipelineStoresAndAtomics` at D3D11 level 11_1.
Both are missing.

## Needed and present

Vulkan 1.3, BC texture compression, `VK_EXT_depth_clip_enable`, custom border colours (not without a format),
timeline semaphores (they cannot be shared between processes), `VK_KHR_maintenance5`, pipeline libraries,
`shaderInt64`, the Vulkan memory model and 256 bytes of push constants.

## What Sarek 1.14.1 loses

Sarek logs a "Degraded features" list at start. From its README, the expected effects here include:

- no transform feedback: D3D11 stream output and D3D9 `ProcessVertices` do not work (particles, grass, skinned
  meshes in some games);
- no geometry shaders: anything a game draws through them is wrong or missing.

Sarek's own copy, blit and resolve passes also used a geometry shader, to write every layer of a layered image in
one draw, whenever the device lacks `VK_EXT_shader_viewport_index_layer`. PanVK on this GPU has neither. Its
compiler stopped at the shader (`Unhandled intrinsic load_per_vertex_input`) and `vkCreateGraphicsPipelines`
crashed. DREDGE hit this on its first pass after about four minutes of loading and exited with a black screen.
`tools/d3dtest/sarek-patches/0001` builds those passes without the geometry shader when the device has none: a
single-layer pass is unchanged, a layered one writes only its first layer. With it DREDGE reached its first screen
and ran for 10 minutes. A geometry shader in a game itself still reaches the same compiler failure.

## Geometry shaders in upstream Mesa

Checked on 2026-11-26 against Mesa main (27.0.0-devel) and its merge requests.

- Experimental support was merged on 2026-11-17
  ([!44118](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/44118)). It emulates the stage in compute
  shaders, using code shared through `src/poly`. It stays off unless the `panvk_enable_gs_xfb` driconf option is
  set; the merge request gives failing tests and a performance regression as the reason.
- The code that launches geometry shader draws exists only for newer Mali GPUs with a command stream front end
  (CSF). Bifrost submits work through the older job manager, and its draw code has no geometry shader handling.
  Setting the option on this GPU is therefore not expected to work. This was not tried.
- No Bifrost work was found. An old draft
  ([!38401](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/38401)) has no geometry code in its draw
  path. Open merge requests for clip distance, cull distance and transform feedback cover only architecture 10
  and up. Unlisted developer branches could have been missed.

A Bifrost version could reuse the shared shader lowering but needs its own draw launch on the job manager. My
estimate is weeks to months for someone who knows PanVK, plus conformance test work. Backporting to 26.3.1 would
also bring in the preparation changes. It is not worth doing for this project: stock DXVK would still miss 11
features, and Sarek 1.14.1 does not require geometry shaders. The gain would be correct rendering in games that
use them.

## Closing the gaps

The sizes are estimates. Apart from geometry shaders, they come from the feature gates, and the driver code behind
each one has not been studied.

| Gap | Where the work is | Estimate |
| --- | --- | --- |
| geometry shaders | PanVK: a Bifrost launch path for the emulation now in Mesa main (above) | large, weeks to months |
| descriptor indexing | PanVK's Bifrost descriptor model | large |
| `multiViewport` | PanVK, tied to how geometry reaches the tiler | medium to large |
| clip and cull distance | PanVK compiler lowering | medium, weeks |
| `nullDescriptor`, `robustBufferAccess2` | PanVK has them on newer GPUs; Bifrost needs its own path | medium |
| `multiDrawIndirect` | PanVK: one hardware job per draw | small to medium |
| `fillModeNonSolid` | A DXVK fork could drop the requirement; only wireframe drawing is affected | small |

Stock DXVK needs all of these, including the large ones. Making it run on this GPU is not a realistic goal for
this project. The practical choices for Direct3D 9 to 11 are DXVK-Sarek 1.14.1 or later, and WineD3D on Panfrost
OpenGL. Fix Sarek problems upstream where possible; its README accepts Mali fixes that leave other devices alone.

Direct3D 12 (VKD3D-Proton) was not checked.
