# DXVK on PanVK (Mali-G52)

What DXVK needs compared with what PanVK offers on the RG DS (Mali-G52 r1, Bifrost v7).

This comes from the device's `vulkaninfo` output (Mesa 26.3.1, Vulkan 1.3.363, kernel 7.2.11-duodeck, with
`PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1`) and from reading the sources. **No Direct3D program has been run yet.**

| Build | Expected on this GPU |
| --- | --- |
| DXVK 2.7.1 and 3.1.1 | Rejects the GPU: 12 required features are missing |
| DXVK-Sarek 1.10.9 | D3D9 and D3D11 cannot create a device: `geometryShader` is mandatory |
| DXVK-Sarek 1.14.1 | Should create a device: its D3D9 and D3D11 frontends demand no optional feature. Missing features can then show up as rendering errors |

## Features PanVK lacks here

"Gate" is the condition in Mesa 26.3.1 `panvk_vX_physical_device.c`. "Never" means it is off on every Mali
generation, so a newer Mali with PanVK would be blocked too.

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

## Closing the gaps

The sizes are estimates from the feature gates. The driver code behind each one has not been studied.

| Gap | Where the work is | Estimate |
| --- | --- | --- |
| geometry shaders | PanVK: emulation in compute shaders. The GPU has no geometry stage in this driver | very large, months |
| descriptor indexing | PanVK's Bifrost descriptor model | large |
| `multiViewport` | PanVK, tied to how geometry reaches the tiler | medium to large |
| clip and cull distance | PanVK compiler lowering | medium, weeks |
| `nullDescriptor`, `robustBufferAccess2` | PanVK has them on newer GPUs; Bifrost needs its own path | medium |
| `multiDrawIndirect` | PanVK: one hardware job per draw | small to medium |
| `fillModeNonSolid` | A DXVK fork could drop the requirement; only wireframe drawing is affected | small |

Stock DXVK needs all of these, including the two largest. Making it run on this GPU is not a realistic goal for
this project. The practical choices for Direct3D 9 to 11 are DXVK-Sarek 1.14.1 or later, and WineD3D on Panfrost
OpenGL. Fix Sarek problems upstream where possible; its README accepts Mali fixes that leave other devices alone.

Direct3D 12 (VKD3D-Proton) was not checked.
