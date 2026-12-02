// From SteamOSXX tools/vkcompbench.c (e7cc22d) by XxJSONDeruloxX, GPL-3.0-or-later.
// Times a compute shader over a 640x480 storage image on the Vulkan device (PanVK here), to find what makes gamescope's composite
// slow on the Mali-G31. Build: cc -O2 -o vkcompbench vkcompbench.c -lvulkan
//   vkcompbench SHADER.spv
// Simple shaders: binding 0 the destination (rgba8 storage image), binding 1 a 640x480 source (combined image sampler, nearest,
// unnormalized coordinates); local size from specialization constants 0 and 1 (layout(local_size_x_id = 0, local_size_y_id = 1)).
// GS=1: gamescope's own composite shaders (src/shaders/cs_composite_blit.comp, compiled with glslangValidator -V
// --target-env vulkan1.2) with gamescope's descriptor set: a uniform block of layer parameters, the target, sampler arrays and the
// shaper and 3D LUTs. Environment:
//   N=100 dispatches   LX=8 LY=8 (simple shaders only)   LINEAR=1 linear destination
//   GS_LAYERS=1  GS_CS=colorspace of layer 0 (0 linear/sRGB view, 1 sRGB, 4 passthru)  GS_EOTF=0 (Gamma 2.2), 1 (PQ), 2 (none)
//   GS_ROT=0..3  GS_FILTER=255 (from view), 0 (emulated bilinear), 1 (nearest)  GS_LUT=1 real-size LUTs (4096 and 17^3), 0 dummies
// Prints the wall time per dispatch, each waited for: GPU time plus submission overhead (about 0.1 ms).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <vulkan/vulkan.h>

#define W 640
#define H 480
#define CHECK(x) do { VkResult r_ = (x); if (r_ != VK_SUCCESS) { fprintf(stderr, "%s failed: %d\n", #x, r_); exit(1); } } while (0)

static VkDevice dev;
static VkPhysicalDevice phys;

static int env(const char *name, int def) {
    const char *v = getenv(name);
    return v && *v ? atoi(v) : def;
}

static uint32_t memtype(uint32_t bits, VkMemoryPropertyFlags want) {
    VkPhysicalDeviceMemoryProperties mp;
    vkGetPhysicalDeviceMemoryProperties(phys, &mp);
    for (uint32_t i = 0; i < mp.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (mp.memoryTypes[i].propertyFlags & want) == want)
            return i;
    fprintf(stderr, "no memory type\n");
    exit(1);
}

static VkDeviceMemory bind_memory(VkImage img, VkMemoryPropertyFlags want) {
    VkMemoryRequirements req;
    vkGetImageMemoryRequirements(dev, img, &req);
    VkMemoryAllocateInfo ai = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = req.size,
                               .memoryTypeIndex = memtype(req.memoryTypeBits, want)};
    VkDeviceMemory mem;
    CHECK(vkAllocateMemory(dev, &ai, NULL, &mem));
    CHECK(vkBindImageMemory(dev, img, mem, 0));
    return mem;
}

static VkImage make_image(VkImageType type, VkFormat format, uint32_t w, uint32_t h, uint32_t d, VkImageUsageFlags usage,
                          VkImageTiling tiling, VkImageCreateFlags flags) {
    VkImageCreateInfo ci = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .flags = flags, .imageType = type, .format = format, .extent = {w, h, d},
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT, .tiling = tiling, .usage = usage,
        .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED,
    };
    VkImage img;
    CHECK(vkCreateImage(dev, &ci, NULL, &img));
    bind_memory(img, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    return img;
}

static VkImageView make_view(VkImage img, VkImageViewType type, VkFormat format) {
    VkImageViewCreateInfo ci = {
        .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = img, .viewType = type, .format = format,
        .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1},
    };
    VkImageView v;
    CHECK(vkCreateImageView(dev, &ci, NULL, &v));
    return v;
}

static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

static void to_layout(VkCommandBuffer cb, VkImage img, VkImageLayout layout) {
    VkImageMemoryBarrier b = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT,
                              VK_IMAGE_LAYOUT_UNDEFINED, layout, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, img,
                              {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
    vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &b);
}

// gamescope's layers_t (scalar layout, VKR_MAX_LAYERS 8)
struct layers {
    float scale[8][2], offset[8][2], opacity[8], ctm[8][12];
    uint32_t borderMask, frameId, blurRadius, shaderFilter, alphaMode;
    float linearToNits, nitsToLinear, itmSdrNits, itmTargetNits;
    uint32_t rotation;
};

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s SHADER.spv (see the comment at the top for the environment)\n", argv[0]);
        return 2;
    }
    int n = env("N", 100), gs = env("GS", 0);
    uint32_t lx = env("LX", 8), ly = env("LY", 8);

    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 1; }
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint32_t *code = malloc(size);
    if (fread(code, 1, size, f) != (size_t)size) { perror("read"); return 1; }
    fclose(f);

    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_2};
    VkInstanceCreateInfo ici = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app};
    VkInstance inst;
    CHECK(vkCreateInstance(&ici, NULL, &inst));
    uint32_t count = 1;
    vkEnumeratePhysicalDevices(inst, &count, &phys);
    if (!count) { fprintf(stderr, "no Vulkan device\n"); return 1; }

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qci = {.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = 0, .queueCount = 1,
                                   .pQueuePriorities = &prio};
    VkPhysicalDeviceVulkan12Features f12 = {.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, .scalarBlockLayout = VK_TRUE};
    VkPhysicalDeviceFeatures2 feats = {.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, .pNext = &f12};
    feats.features.shaderStorageImageWriteWithoutFormat = VK_TRUE;
    VkDeviceCreateInfo dci = {.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .pNext = &feats, .queueCreateInfoCount = 1,
                              .pQueueCreateInfos = &qci};
    CHECK(vkCreateDevice(phys, &dci, NULL, &dev));
    VkQueue queue;
    vkGetDeviceQueue(dev, 0, 0, &queue);

    VkImageTiling dst_tiling = env("LINEAR", 0) ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL;
    VkImage dst = make_image(VK_IMAGE_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM, W, H, 1, VK_IMAGE_USAGE_STORAGE_BIT, dst_tiling, 0);
    VkImage src = make_image(VK_IMAGE_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM, W, H, 1, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT,
                             VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT);
    VkImageView dview = make_view(dst, VK_IMAGE_VIEW_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM);
    // gamescope samples an sRGB view when the layer's colorspace is "linear" (0)
    VkImageView sview = make_view(src, VK_IMAGE_VIEW_TYPE_2D,
                                  gs && env("GS_CS", 1) == 0 ? VK_FORMAT_R8G8B8A8_SRGB : VK_FORMAT_R8G8B8A8_UNORM);
    VkSamplerCreateInfo sci = {
        .sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, .magFilter = VK_FILTER_NEAREST, .minFilter = VK_FILTER_NEAREST,
        .addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE, .addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
        .addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE, .unnormalizedCoordinates = VK_TRUE,
    };
    VkSampler sampler, lsampler;
    CHECK(vkCreateSampler(dev, &sci, NULL, &sampler));
    sci.magFilter = sci.minFilter = VK_FILTER_LINEAR;
    sci.unnormalizedCoordinates = VK_FALSE;
    CHECK(vkCreateSampler(dev, &sci, NULL, &lsampler));

    VkImage lut1, lut3;
    VkImageView lut1view = VK_NULL_HANDLE, lut3view = VK_NULL_HANDLE;
    VkBuffer ubo = VK_NULL_HANDLE;
    if (gs) {
        int real = env("GS_LUT", 1);
        lut1 = make_image(VK_IMAGE_TYPE_1D, VK_FORMAT_R16G16B16A16_UNORM, real ? 4096 : 1, 1, 1, VK_IMAGE_USAGE_SAMPLED_BIT, VK_IMAGE_TILING_OPTIMAL, 0);
        lut3 = make_image(VK_IMAGE_TYPE_3D, VK_FORMAT_R16G16B16A16_UNORM, real ? 17 : 1, real ? 17 : 1, real ? 17 : 1, VK_IMAGE_USAGE_SAMPLED_BIT,
                          VK_IMAGE_TILING_OPTIMAL, 0);
        lut1view = make_view(lut1, VK_IMAGE_VIEW_TYPE_1D, VK_FORMAT_R16G16B16A16_UNORM);
        lut3view = make_view(lut3, VK_IMAGE_VIEW_TYPE_3D, VK_FORMAT_R16G16B16A16_UNORM);

        struct layers l = {0};
        l.scale[0][0] = l.scale[0][1] = 1.0f;
        for (int i = 0; i < 8; i++) {
            l.opacity[i] = 1.0f;
            l.ctm[i][0] = l.ctm[i][5] = l.ctm[i][10] = 1.0f;   // identity: three vec4 columns
        }
        l.shaderFilter = env("GS_FILTER", 255);
        l.rotation = env("GS_ROT", 0);
        VkBufferCreateInfo bci = {.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = sizeof l, .usage = VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT};
        CHECK(vkCreateBuffer(dev, &bci, NULL, &ubo));
        VkMemoryRequirements req;
        vkGetBufferMemoryRequirements(dev, ubo, &req);
        VkMemoryAllocateInfo ai = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = req.size,
                                   .memoryTypeIndex = memtype(req.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)};
        VkDeviceMemory umem;
        CHECK(vkAllocateMemory(dev, &ai, NULL, &umem));
        CHECK(vkBindBufferMemory(dev, ubo, umem, 0));
        void *p;
        CHECK(vkMapMemory(dev, umem, 0, sizeof l, 0, &p));
        memcpy(p, &l, sizeof l);
    }

    VkDescriptorSetLayoutBinding simple[2] = {
        {0, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 1, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {1, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
    };
    VkDescriptorSetLayoutBinding gsb[7] = {
        {0, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 1, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {2, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 1, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {3, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 16, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {4, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 16, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {5, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 2, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
        {6, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 2, VK_SHADER_STAGE_COMPUTE_BIT, NULL},
    };
    VkDescriptorSetLayoutCreateInfo lci = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
                                           .bindingCount = gs ? 7 : 2, .pBindings = gs ? gsb : simple};
    VkDescriptorSetLayout dsl;
    CHECK(vkCreateDescriptorSetLayout(dev, &lci, NULL, &dsl));
    VkPipelineLayoutCreateInfo plci = {.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .setLayoutCount = 1, .pSetLayouts = &dsl};
    VkPipelineLayout pl;
    CHECK(vkCreatePipelineLayout(dev, &plci, NULL, &pl));

    VkShaderModuleCreateInfo smci = {.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = size, .pCode = code};
    VkShaderModule sm;
    CHECK(vkCreateShaderModule(dev, &smci, NULL, &sm));
    // simple: local size (ids 0, 1). gamescope: c_layerCount, c_ycbcrMask, c_compositing_debug, c_blur_layer_count,
    // c_colorspaceMask, c_output_eotf, (6 unused), c_itm_enable
    uint32_t spec[8] = {lx, ly};
    VkSpecializationMapEntry me[8];
    uint32_t nspec = 2;
    if (gs) {
        uint32_t v[8] = {env("GS_LAYERS", 1), 0, 0, 0, env("GS_CS", 1), env("GS_EOTF", 0), 0, 0};
        memcpy(spec, v, sizeof v);
        nspec = 8;
    }
    for (uint32_t i = 0; i < nspec; i++)
        me[i] = (VkSpecializationMapEntry){i, i * 4, 4};
    VkSpecializationInfo si = {nspec, me, nspec * 4, spec};
    VkComputePipelineCreateInfo cpci = {
        .sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
        .stage = {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_COMPUTE_BIT, sm, "main", &si},
        .layout = pl,
    };
    VkPipeline pipe;
    CHECK(vkCreateComputePipelines(dev, VK_NULL_HANDLE, 1, &cpci, NULL, &pipe));

    VkDescriptorPoolSize ps[3] = {{VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, 2}, {VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 36},
                                  {VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, 1}};
    VkDescriptorPoolCreateInfo dpci = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1, .poolSizeCount = 3, .pPoolSizes = ps};
    VkDescriptorPool dp;
    CHECK(vkCreateDescriptorPool(dev, &dpci, NULL, &dp));
    VkDescriptorSetAllocateInfo dsai = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = dp, .descriptorSetCount = 1,
                                        .pSetLayouts = &dsl};
    VkDescriptorSet ds;
    CHECK(vkAllocateDescriptorSets(dev, &dsai, &ds));
    VkDescriptorImageInfo dii = {VK_NULL_HANDLE, dview, VK_IMAGE_LAYOUT_GENERAL};
    VkDescriptorImageInfo sii[16], l1[2], l3[2];
    for (int i = 0; i < 16; i++)
        sii[i] = (VkDescriptorImageInfo){sampler, sview, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
    for (int i = 0; i < 2; i++) {
        l1[i] = (VkDescriptorImageInfo){lsampler, lut1view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
        l3[i] = (VkDescriptorImageInfo){lsampler, lut3view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL};
    }
    VkDescriptorBufferInfo ubi = {ubo, 0, sizeof(struct layers)};
    if (gs) {
        VkWriteDescriptorSet w[7] = {
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 0, 0, 1, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, NULL, &ubi, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 1, 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &dii, NULL, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 2, 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &dii, NULL, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 3, 0, 16, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, sii, NULL, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 4, 0, 16, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, sii, NULL, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 5, 0, 2, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, l1, NULL, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 6, 0, 2, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, l3, NULL, NULL},
        };
        vkUpdateDescriptorSets(dev, 7, w, 0, NULL);
    } else {
        VkWriteDescriptorSet w[2] = {
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 0, 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, &dii, NULL, NULL},
            {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, ds, 1, 0, 1, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, sii, NULL, NULL},
        };
        vkUpdateDescriptorSets(dev, 2, w, 0, NULL);
    }

    VkCommandPoolCreateInfo cpi = {.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .queueFamilyIndex = 0};
    VkCommandPool cp;
    CHECK(vkCreateCommandPool(dev, &cpi, NULL, &cp));
    VkCommandBufferAllocateInfo cbai = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = cp,
                                        .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 2};
    VkCommandBuffer cb[2];
    CHECK(vkAllocateCommandBuffers(dev, &cbai, cb));
    VkFenceCreateInfo fci = {.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    VkFence fence;
    CHECK(vkCreateFence(dev, &fci, NULL, &fence));

    // cb[0]: layouts, and the source cleared to a colour; cb[1]: the dispatch
    VkCommandBufferBeginInfo bi = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    CHECK(vkBeginCommandBuffer(cb[0], &bi));
    to_layout(cb[0], dst, VK_IMAGE_LAYOUT_GENERAL);
    to_layout(cb[0], src, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
    VkClearColorValue cc = {.float32 = {0.25f, 0.5f, 0.75f, 1.0f}};
    VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    vkCmdClearColorImage(cb[0], src, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cc, 1, &range);
    VkImageMemoryBarrier sb = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
                               VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                               VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, src, range};
    vkCmdPipelineBarrier(cb[0], VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &sb);
    if (gs) {
        to_layout(cb[0], lut1, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
        to_layout(cb[0], lut3, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    }
    CHECK(vkEndCommandBuffer(cb[0]));

    if (gs) lx = ly = 8;   // gamescope's local size
    CHECK(vkBeginCommandBuffer(cb[1], &bi));
    vkCmdBindPipeline(cb[1], VK_PIPELINE_BIND_POINT_COMPUTE, pipe);
    vkCmdBindDescriptorSets(cb[1], VK_PIPELINE_BIND_POINT_COMPUTE, pl, 0, 1, &ds, 0, NULL);
    vkCmdDispatch(cb[1], (W + lx - 1) / lx, (H + ly - 1) / ly, 1);
    CHECK(vkEndCommandBuffer(cb[1]));

    VkSubmitInfo sub = {.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cb[0]};
    CHECK(vkQueueSubmit(queue, 1, &sub, fence));
    CHECK(vkWaitForFences(dev, 1, &fence, VK_TRUE, UINT64_MAX));
    sub.pCommandBuffers = &cb[1];
    for (int i = 0; i < 3; i++) {   // warm-up
        vkResetFences(dev, 1, &fence);
        CHECK(vkQueueSubmit(queue, 1, &sub, fence));
        CHECK(vkWaitForFences(dev, 1, &fence, VK_TRUE, UINT64_MAX));
    }
    double best = 1e9, total = 0;
    for (int i = 0; i < n; i++) {
        double t0 = now();
        vkResetFences(dev, 1, &fence);
        CHECK(vkQueueSubmit(queue, 1, &sub, fence));
        CHECK(vkWaitForFences(dev, 1, &fence, VK_TRUE, UINT64_MAX));
        double t = now() - t0;
        total += t;
        if (t < best) best = t;
    }
    printf("%s: %.2f ms per dispatch (best %.2f) over %d\n", argv[1], total / n * 1e3, best * 1e3, n);
    return 0;
}
