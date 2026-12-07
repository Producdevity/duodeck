# DXVK on PanVK (Mali-G52)

What DXVK needs compared with what PanVK offers on the RG DS (Mali-G52 r1, Bifrost v7). Source: the device's
`vulkaninfo` (Mesa 26.3.1, Vulkan 1.3.363, kernel 7.2.11-duodeck, `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1`), the sources and
the test programs below.

| Build | On this GPU |
| --- | --- |
| DXVK 2.7.1 and 3.1.1 | Rejects the GPU: 12 required features are missing |
| DXVK-Sarek 1.10.9 | D3D9 and D3D11 cannot create a device: `geometryShader` is mandatory |
| DXVK-Sarek 1.14.1 | Creates a device: its D3D9 and D3D11 frontends demand no optional feature. Missing features can show up as rendering errors |

By default DuoDeck runs D3D8 and D3D9 on WineD3D and D3D10 and D3D11 on Sarek, chosen by the Direct3D version a game
loads ([how it works](games.md#per-direct3d-version-duodeck_d3d11)).

`packages/duodeck-proton` builds the same split into Proton itself (`PROTON_USE_WINED3D9=1` selects Wine's `d3d8` and
`d3d9`). It is not built or shipped yet.

## Measured on the RG DS

`tools/build-d3dtests.sh` builds Sarek 1.14.1 and two test programs (the same scene in D3D9 and D3D11). Under Proton 11.0
(ARM64), 30 s each, backends alternated:

| | WineD3D (Panfrost OpenGL) | Sarek 1.14.1, ARM64EC |
| --- | --- | --- |
| D3D9 steady fps, 3 runs | 47.1, 47.1, 43.0 | 42.1, 42.1, 37.7 |
| D3D11 steady fps, 3 runs | fails | 40.8, 40.5, 39.6 |
| GPU faults, crashes, hangs | none | none |
| Picture against WineD3D | reference | 0.8 % of pixels differ by more than 2 of 255, none by more than 16 |

- Sarek logs custom border colours, transform feedback, depth bounds and non-seamless cube maps as degraded.
- WineD3D offers D3D11 only at feature level 9_3 here, and `CreateVertexShader` fails with `E_INVALIDARG` (its OpenGL
  renderer needs GLSL 1.50 for shader model 4; Panfrost offers 1.40; see [compatibility-parity.md](compatibility-parity.md)).
  Games see the same (BALLxPIT, DREDGE), so D3D10 and D3D11 games need Sarek.
- In D3D9 WineD3D is about 5 fps ahead, about the drift between runs. Sarek's x86-64 build was slower than ARM64EC (36.8
  against 42 fps in D3D9).
- The scene uses no geometry shaders or stream output, and 30 s cannot show shader-compile stutter.

## Features PanVK lacks here

"Gate" is the condition in Mesa 26.3.1 `panvk_vX_physical_device.c`; "never" means 26.3.1 turns it off on every Mali
generation.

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

Sarek 1.10.9 also asks for `variableMultisampleRate` and `vertexPipelineStoresAndAtomics` at D3D11 level 11_1; both are
missing. Present: Vulkan 1.3, BC texture compression, `VK_EXT_depth_clip_enable`, custom border colours (not without a
format), timeline semaphores (not shareable between processes), `VK_KHR_maintenance5`, pipeline libraries, `shaderInt64`,
the memory model and 256 bytes of push constants.

## What Sarek 1.14.1 loses

- No transform feedback: D3D11 stream output and D3D9 `ProcessVertices` fail (particles, grass, skinned meshes in some
  games).
- No geometry shaders: whatever a game draws through them is wrong or missing, and the compiler fails on the shader
  (`Unhandled intrinsic load_per_vertex_input`).
- Sarek's own copy, blit and resolve passes used a geometry shader to write every layer of a layered image in one draw
  when `VK_EXT_shader_viewport_index_layer` is missing, which crashed `vkCreateGraphicsPipelines` (DREDGE).
  `tools/d3dtest/sarek-patches/0001` builds those passes without it: a layered pass writes only its first layer. DREDGE
  then reached its first screen and ran 10 minutes.

Stock DXVK would still miss 11 features without geometry shaders. The practical choices for Direct3D 9 to 11 are
DXVK-Sarek 1.14.1 or later and WineD3D on Panfrost OpenGL; Sarek's README accepts Mali fixes that leave other devices
alone. Upstream Mesa's geometry shader work does not cover Bifrost, and a Mali-specific PanVK build is evaluated in
[compatibility-parity.md](compatibility-parity.md#jimvulkanmali-panvk). Direct3D 12 (VKD3D-Proton) was not checked here;
see [components.md](components.md).
