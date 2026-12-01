// Geometry shader and transform feedback check for a Vulkan driver, without a window.
// Usage: gsxfb [repeat]    prints one RESULT line per case and exits 0 only when every supported case passes.
//   gs      points expanded to 4 coloured squares by a geometry shader, read back and compared pixel by pixel
//   xfb     vertex shader outputs captured with rasterization discarded, plus the primitives-written query
//   gsxfb   geometry shader triangle strips captured as triangles, in the order the Vulkan spec gives
//   streams geometry shader writing 1 point to stream 0 and 2 to stream 1, each stream to its own buffer
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
#include <vulkan/vulkan.h>
#include "shaders.h"

#define W 64
#define H 64
#define CK(x) do { VkResult r_ = (x); if (r_ != VK_SUCCESS) { printf("FAIL %s = %d (line %d)\n", #x, r_, __LINE__); exit(2); } } while (0)

static VkInstance inst;
static VkPhysicalDevice pd;
static VkDevice dev;
static VkQueue q;
static VkCommandPool pool;
static uint32_t qfam;
static PFN_vkCmdBindTransformFeedbackBuffersEXT BindXfb;
static PFN_vkCmdBeginTransformFeedbackEXT BeginXfb;
static PFN_vkCmdEndTransformFeedbackEXT EndXfb;
static PFN_vkCmdBeginQueryIndexedEXT BeginQI;
static PFN_vkCmdEndQueryIndexedEXT EndQI;

typedef struct { VkBuffer b; VkDeviceMemory m; void *p; } Buf;

static uint32_t memtype(uint32_t bits, VkMemoryPropertyFlags want) {
    VkPhysicalDeviceMemoryProperties mp;
    vkGetPhysicalDeviceMemoryProperties(pd, &mp);
    for (uint32_t i = 0; i < mp.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (mp.memoryTypes[i].propertyFlags & want) == want) return i;
    printf("FAIL no memory type\n");
    exit(2);
}

static Buf mkbuf(VkDeviceSize size, VkBufferUsageFlags usage) {
    Buf r;
    VkBufferCreateInfo bi = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, 0, 0, size, usage, VK_SHARING_MODE_EXCLUSIVE};
    CK(vkCreateBuffer(dev, &bi, 0, &r.b));
    VkMemoryRequirements mr;
    vkGetBufferMemoryRequirements(dev, r.b, &mr);
    VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, 0, mr.size,
        memtype(mr.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)};
    CK(vkAllocateMemory(dev, &ai, 0, &r.m));
    CK(vkBindBufferMemory(dev, r.b, r.m, 0));
    CK(vkMapMemory(dev, r.m, 0, size, 0, &r.p));
    memset(r.p, 0xcd, size);
    return r;
}

static VkShaderModule mod(const uint32_t *code, size_t size) {
    VkShaderModuleCreateInfo ci = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, 0, 0, size, code};
    VkShaderModule m;
    CK(vkCreateShaderModule(dev, &ci, 0, &m));
    return m;
}

static VkPipeline pipeline(VkRenderPass rp, VkPipelineLayout pl, VkShaderModule vs, VkShaderModule gs, VkShaderModule fs,
                           VkPrimitiveTopology topo, int discard) {
    VkPipelineShaderStageCreateInfo st[3];
    int n = 0;
    VkShaderModule mods[3] = {vs, gs, fs};
    VkShaderStageFlagBits stages[3] = {VK_SHADER_STAGE_VERTEX_BIT, VK_SHADER_STAGE_GEOMETRY_BIT, VK_SHADER_STAGE_FRAGMENT_BIT};
    for (int i = 0; i < 3; i++)
        if (mods[i]) st[n++] = (VkPipelineShaderStageCreateInfo){VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, 0, 0, stages[i], mods[i], "main"};
    VkPipelineVertexInputStateCreateInfo vi = {VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo ia = {VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, 0, 0, topo};
    VkViewport vp = {0, 0, W, H, 0, 1};
    VkRect2D sc = {{0, 0}, {W, H}};
    VkPipelineViewportStateCreateInfo vps = {VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, 0, 0, 1, &vp, 1, &sc};
    VkPipelineRasterizationStateCreateInfo rs = {VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO, 0, 0, 0,
        discard ? VK_TRUE : VK_FALSE, VK_POLYGON_MODE_FILL, VK_CULL_MODE_NONE, VK_FRONT_FACE_COUNTER_CLOCKWISE};
    rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms = {VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, 0, 0, VK_SAMPLE_COUNT_1_BIT};
    VkPipelineColorBlendAttachmentState ba = {0};
    ba.colorWriteMask = 0xf;
    VkPipelineColorBlendStateCreateInfo cb = {VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
    cb.attachmentCount = 1;
    cb.pAttachments = &ba;
    VkGraphicsPipelineCreateInfo ci = {VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
    ci.stageCount = n;
    ci.pStages = st;
    ci.pVertexInputState = &vi;
    ci.pInputAssemblyState = &ia;
    ci.pViewportState = &vps;
    ci.pRasterizationState = &rs;
    ci.pMultisampleState = &ms;
    ci.pColorBlendState = &cb;
    ci.layout = pl;
    ci.renderPass = rp;
    VkPipeline p;
    CK(vkCreateGraphicsPipelines(dev, 0, 1, &ci, 0, &p));
    return p;
}

static VkCommandBuffer begin(void) {
    VkCommandBufferAllocateInfo ai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, 0, pool, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
    VkCommandBuffer c;
    CK(vkAllocateCommandBuffers(dev, &ai, &c));
    VkCommandBufferBeginInfo bi = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, 0, VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    CK(vkBeginCommandBuffer(c, &bi));
    return c;
}

static double submit(VkCommandBuffer c) {
    CK(vkEndCommandBuffer(c));
    VkFenceCreateInfo fi = {VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    VkFence f;
    CK(vkCreateFence(dev, &fi, 0, &f));
    VkSubmitInfo si = {VK_STRUCTURE_TYPE_SUBMIT_INFO};
    si.commandBufferCount = 1;
    si.pCommandBuffers = &c;
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    CK(vkQueueSubmit(q, 1, &si, f));
    VkResult r = vkWaitForFences(dev, 1, &f, VK_TRUE, 5000000000ull);
    clock_gettime(CLOCK_MONOTONIC, &b);
    if (r != VK_SUCCESS) { printf("FAIL fence wait = %d (GPU hang?)\n", r); exit(3); }
    vkDestroyFence(dev, f, 0);
    vkFreeCommandBuffers(dev, pool, 1, &c);
    return (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6;
}

// Render pass, colour target and readback shared by the cases that draw.
static VkRenderPass rp;
static VkFramebuffer fb;
static VkImage img;
static Buf rb;

static void target(void) {
    VkAttachmentDescription ad = {0, VK_FORMAT_R8G8B8A8_UNORM, VK_SAMPLE_COUNT_1_BIT, VK_ATTACHMENT_LOAD_OP_CLEAR,
        VK_ATTACHMENT_STORE_OP_STORE, VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_ATTACHMENT_STORE_OP_DONT_CARE,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL};
    VkAttachmentReference ar = {0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription sd = {0, VK_PIPELINE_BIND_POINT_GRAPHICS, 0, 0, 1, &ar};
    VkSubpassDependency dep = {0, VK_SUBPASS_EXTERNAL, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
        VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT};
    VkRenderPassCreateInfo rci = {VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, 0, 0, 1, &ad, 1, &sd, 1, &dep};
    CK(vkCreateRenderPass(dev, &rci, 0, &rp));
    VkImageCreateInfo ii = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, 0, 0, VK_IMAGE_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM, {W, H, 1}, 1, 1,
        VK_SAMPLE_COUNT_1_BIT, VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT};
    CK(vkCreateImage(dev, &ii, 0, &img));
    VkMemoryRequirements mr;
    vkGetImageMemoryRequirements(dev, img, &mr);
    VkMemoryAllocateInfo mai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, 0, mr.size, memtype(mr.memoryTypeBits, 0)};
    VkDeviceMemory m;
    CK(vkAllocateMemory(dev, &mai, 0, &m));
    CK(vkBindImageMemory(dev, img, m, 0));
    VkImageViewCreateInfo vci = {VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, 0, 0, img, VK_IMAGE_VIEW_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM};
    vci.subresourceRange = (VkImageSubresourceRange){VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkImageView v;
    CK(vkCreateImageView(dev, &vci, 0, &v));
    VkFramebufferCreateInfo fci = {VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, 0, 0, rp, 1, &v, W, H, 1};
    CK(vkCreateFramebuffer(dev, &fci, 0, &fb));
    rb = mkbuf(W * H * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
}

static void pass_begin(VkCommandBuffer c) {
    VkClearValue cv = {{{0, 0, 0, 1}}};
    VkRenderPassBeginInfo bi = {VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, 0, rp, fb, {{0, 0}, {W, H}}, 1, &cv};
    vkCmdBeginRenderPass(c, &bi, VK_SUBPASS_CONTENTS_INLINE);
}

static void pass_end_readback(VkCommandBuffer c) {
    vkCmdEndRenderPass(c);
    VkBufferImageCopy r = {0, 0, 0, {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}, {0, 0, 0}, {W, H, 1}};
    vkCmdCopyImageToBuffer(c, img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, rb.b, 1, &r);
    VkMemoryBarrier mb = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, 0, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT};
    vkCmdPipelineBarrier(c, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &mb, 0, 0, 0, 0);
}

static void xfb_barrier(VkCommandBuffer c) {
    VkMemoryBarrier mb = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, 0, VK_ACCESS_TRANSFORM_FEEDBACK_WRITE_BIT_EXT, VK_ACCESS_HOST_READ_BIT};
    vkCmdPipelineBarrier(c, VK_PIPELINE_STAGE_TRANSFORM_FEEDBACK_BIT_EXT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &mb, 0, 0, 0, 0);
}

static int result(const char *name, int ok, const char *detail, double ms) {
    printf("RESULT %-8s %s %.2f ms %s\n", name, ok ? "PASS" : "FAIL", ms, detail);
    return ok;
}

static const uint8_t colours[4][3] = {{255, 0, 0}, {0, 255, 0}, {0, 0, 255}, {255, 255, 0}};

static int case_gs(VkPipelineLayout pl, int repeat) {
    VkPipeline p = pipeline(rp, pl, mod(gs_vs, sizeof gs_vs), mod(gs_gs, sizeof gs_gs), mod(gs_fs, sizeof gs_fs),
                            VK_PRIMITIVE_TOPOLOGY_POINT_LIST, 0);
    double ms = 0;
    for (int i = 0; i < repeat; i++) {
        VkCommandBuffer c = begin();
        pass_begin(c);
        vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_GRAPHICS, p);
        vkCmdDraw(c, 4, 1, 0, 0);
        pass_end_readback(c);
        ms += submit(c);
    }
    const uint8_t *px = rb.p;
    int bad = 0, lit = 0, first = -1;
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            int qx = x / 32, qy = y / 32, inside = (x % 32) >= 8 && (x % 32) < 24 && (y % 32) >= 8 && (y % 32) < 24;
            const uint8_t *want = colours[qy * 2 + qx], *got = px + (y * W + x) * 4;
            uint8_t zero[3] = {0, 0, 0};
            if (!inside) want = zero;
            if (got[0] || got[1] || got[2]) lit++;
            if (memcmp(got, want, 3)) { bad++; if (first < 0) first = y * W + x; }
        }
    char d[160];
    if (first >= 0) {
        const uint8_t *g = px + first * 4;
        snprintf(d, sizeof d, "%d/%d pixels wrong, %d lit; first (%d,%d) = %d,%d,%d", bad, W * H, lit, first % W, first / W, g[0], g[1], g[2]);
    } else snprintf(d, sizeof d, "%d lit pixels as expected", lit);
    return result("gs", !bad, d, ms / repeat);
}

static VkQueryPool xfbquery(void) {
    VkQueryPoolCreateInfo ci = {VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, 0, 0, VK_QUERY_TYPE_TRANSFORM_FEEDBACK_STREAM_EXT, 2};
    VkQueryPool qp;
    CK(vkCreateQueryPool(dev, &ci, 0, &qp));
    return qp;
}

// Results of a transform feedback stream query: primitives written, primitives needed.
static void readq(VkQueryPool qp, uint32_t i, uint64_t out[2]) {
    out[0] = out[1] = ~0ull;
    VkResult r = vkGetQueryPoolResults(dev, qp, i, 1, 16, out, 16, VK_QUERY_RESULT_64_BIT | VK_QUERY_RESULT_WAIT_BIT);
    if (r != VK_SUCCESS) printf("query %u result = %d\n", i, r);
}

static int case_xfb(VkPipelineLayout pl, int repeat) {
    VkPipeline p = pipeline(rp, pl, mod(xfb_vs, sizeof xfb_vs), 0, 0, VK_PRIMITIVE_TOPOLOGY_POINT_LIST, 1);
    Buf xb = mkbuf(6 * 16 + 64, VK_BUFFER_USAGE_TRANSFORM_FEEDBACK_BUFFER_BIT_EXT);
    VkQueryPool qp = xfbquery();
    double ms = 0;
    for (int i = 0; i < repeat; i++) {
        memset(xb.p, 0xcd, 6 * 16 + 64);
        VkCommandBuffer c = begin();
        vkCmdResetQueryPool(c, qp, 0, 2);
        pass_begin(c);
        vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_GRAPHICS, p);
        VkDeviceSize off = 0;
        BindXfb(c, 0, 1, &xb.b, &off, 0);
        BeginQI(c, qp, 0, 0, 0);
        BeginXfb(c, 0, 0, 0, 0);
        vkCmdDraw(c, 3, 2, 0, 0);
        EndXfb(c, 0, 0, 0, 0);
        EndQI(c, qp, 0, 0);
        vkCmdEndRenderPass(c);
        xfb_barrier(c);
        ms += submit(c);
    }
    uint64_t qr[2];
    readq(qp, 0, qr);
    const float *f = xb.p;
    int bad = 0;
    for (int inst = 0; inst < 2; inst++)
        for (int v = 0; v < 3; v++) {
            const float *e = f + (inst * 3 + v) * 4;
            if (e[0] != v || e[1] != v * 2 + 0.5f || e[2] != inst || e[3] != 7) bad++;
        }
    const uint8_t *tail = (const uint8_t *)xb.p + 96;
    int overrun = 0;
    for (int i = 0; i < 64; i++) overrun |= tail[i] != 0xcd;
    char d[200];
    snprintf(d, sizeof d, "%d/6 vertices wrong, overrun %d, query written %llu needed %llu; v0 = %g %g %g %g", bad, overrun,
             (unsigned long long)qr[0], (unsigned long long)qr[1], f[0], f[1], f[2], f[3]);
    return result("xfb", !bad && !overrun && qr[0] == 6 && qr[1] == 6, d, ms / repeat);
}

static int case_gsxfb(VkPipelineLayout pl, int repeat) {
    VkPipeline p = pipeline(rp, pl, mod(gsxfb_vs, sizeof gsxfb_vs), mod(gsxfb_gs, sizeof gsxfb_gs), 0,
                            VK_PRIMITIVE_TOPOLOGY_POINT_LIST, 1);
    Buf xb = mkbuf(12 * 16 + 64, VK_BUFFER_USAGE_TRANSFORM_FEEDBACK_BUFFER_BIT_EXT);
    VkQueryPool qp = xfbquery();
    double ms = 0;
    for (int i = 0; i < repeat; i++) {
        memset(xb.p, 0xcd, 12 * 16 + 64);
        VkCommandBuffer c = begin();
        vkCmdResetQueryPool(c, qp, 0, 2);
        pass_begin(c);
        vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_GRAPHICS, p);
        VkDeviceSize off = 0;
        BindXfb(c, 0, 1, &xb.b, &off, 0);
        BeginQI(c, qp, 0, 0, 0);
        BeginXfb(c, 0, 0, 0, 0);
        vkCmdDraw(c, 2, 1, 0, 0);
        EndXfb(c, 0, 0, 0, 0);
        EndQI(c, qp, 0, 0);
        vkCmdEndRenderPass(c);
        xfb_barrier(c);
        ms += submit(c);
    }
    uint64_t qr[2];
    readq(qp, 0, qr);
    // Strip vertices k = 0..3 of point n carry (n, k). Triangle i of a strip is (i, i+1+i%2, i+2-i%2).
    static const int order[2][3] = {{0, 1, 2}, {1, 3, 2}};
    const float *f = xb.p;
    int bad = 0, gl_order = 0;
    for (int n = 0; n < 2; n++)
        for (int t = 0; t < 2; t++)
            for (int v = 0; v < 3; v++) {
                const float *e = f + ((n * 2 + t) * 3 + v) * 4;
                if (e[0] != n || e[1] != order[t][v] || e[2] != 0 || e[3] != 1) bad++;
                static const int glo[2][3] = {{0, 1, 2}, {2, 1, 3}};
                if (e[0] == n && e[1] == glo[t][v]) gl_order++;
            }
    char d[200];
    snprintf(d, sizeof d, "%d/12 vertices wrong%s, query written %llu needed %llu; v3 = %g %g %g %g", bad,
             bad && gl_order == 12 ? " (OpenGL strip order)" : "", (unsigned long long)qr[0], (unsigned long long)qr[1],
             f[12], f[13], f[14], f[15]);
    return result("gsxfb", !bad && qr[0] == 4 && qr[1] == 4, d, ms / repeat);
}

static int case_streams(VkPipelineLayout pl, int repeat) {
    VkPipeline p = pipeline(rp, pl, mod(gsxfb_vs, sizeof gsxfb_vs), mod(streams_gs, sizeof streams_gs), 0,
                            VK_PRIMITIVE_TOPOLOGY_POINT_LIST, 1);
    Buf b0 = mkbuf(3 * 16 + 64, VK_BUFFER_USAGE_TRANSFORM_FEEDBACK_BUFFER_BIT_EXT);
    Buf b1 = mkbuf(6 * 16 + 64, VK_BUFFER_USAGE_TRANSFORM_FEEDBACK_BUFFER_BIT_EXT);
    VkQueryPool qp = xfbquery();
    double ms = 0;
    for (int i = 0; i < repeat; i++) {
        memset(b0.p, 0xcd, 3 * 16 + 64);
        memset(b1.p, 0xcd, 6 * 16 + 64);
        VkCommandBuffer c = begin();
        vkCmdResetQueryPool(c, qp, 0, 2);
        pass_begin(c);
        vkCmdBindPipeline(c, VK_PIPELINE_BIND_POINT_GRAPHICS, p);
        VkBuffer bs[2] = {b0.b, b1.b};
        VkDeviceSize offs[2] = {0, 0};
        BindXfb(c, 0, 2, bs, offs, 0);
        BeginQI(c, qp, 0, 0, 0);
        BeginQI(c, qp, 1, 0, 1);
        BeginXfb(c, 0, 0, 0, 0);
        vkCmdDraw(c, 3, 1, 0, 0);
        EndXfb(c, 0, 0, 0, 0);
        EndQI(c, qp, 1, 1);
        EndQI(c, qp, 0, 0);
        vkCmdEndRenderPass(c);
        xfb_barrier(c);
        ms += submit(c);
    }
    uint64_t q0[2], q1[2];
    readq(qp, 0, q0);
    readq(qp, 1, q1);
    const float *f0 = b0.p, *f1 = b1.p;
    int bad = 0;
    for (int n = 0; n < 3; n++) {
        if (f0[n * 4] != n || f0[n * 4 + 1] != 100) bad++;
        for (int k = 0; k < 2; k++)
            if (f1[(n * 2 + k) * 4] != n || f1[(n * 2 + k) * 4 + 1] != 200 + k) bad++;
    }
    char d[200];
    snprintf(d, sizeof d, "%d/9 vertices wrong, stream 0 written %llu, stream 1 written %llu", bad,
             (unsigned long long)q0[0], (unsigned long long)q1[0]);
    return result("streams", !bad && q0[0] == 3 && q1[0] == 6, d, ms / repeat);
}

int main(int argc, char **argv) {
    int repeat = argc > 1 ? atoi(argv[1]) : 1;
    VkApplicationInfo app = {VK_STRUCTURE_TYPE_APPLICATION_INFO, 0, "gsxfb", 1, 0, 0, VK_API_VERSION_1_1};
    VkInstanceCreateInfo ici = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, 0, 0, &app};
    CK(vkCreateInstance(&ici, 0, &inst));
    uint32_t n = 1;
    VkResult er = vkEnumeratePhysicalDevices(inst, &n, &pd);
    if (n == 0 || (er != VK_SUCCESS && er != VK_INCOMPLETE)) { printf("FAIL no Vulkan device\n"); return 2; }
    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(pd, &props);
    VkPhysicalDeviceTransformFeedbackFeaturesEXT xf = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TRANSFORM_FEEDBACK_FEATURES_EXT};
    VkPhysicalDeviceFeatures2 f2 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &xf};
    vkGetPhysicalDeviceFeatures2(pd, &f2);
    uint32_t ne = 0;
    vkEnumerateDeviceExtensionProperties(pd, 0, &ne, 0);
    VkExtensionProperties *ext = calloc(ne, sizeof *ext);
    vkEnumerateDeviceExtensionProperties(pd, 0, &ne, ext);
    int has_xfb_ext = 0;
    for (uint32_t i = 0; i < ne; i++) has_xfb_ext |= !strcmp(ext[i].extensionName, VK_EXT_TRANSFORM_FEEDBACK_EXTENSION_NAME);
    int gs = f2.features.geometryShader, xfb = has_xfb_ext && xf.transformFeedback, streams = xfb && xf.geometryStreams;
    VkPhysicalDeviceTransformFeedbackPropertiesEXT xp = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TRANSFORM_FEEDBACK_PROPERTIES_EXT};
    VkPhysicalDeviceProperties2 p2 = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &xp};
    if (xfb) vkGetPhysicalDeviceProperties2(pd, &p2);
    printf("device %s driver %u.%u.%u geometryShader %d transformFeedback %d geometryStreams %d maxStreams %u queries %d\n",
           props.deviceName, VK_VERSION_MAJOR(props.driverVersion), VK_VERSION_MINOR(props.driverVersion),
           VK_VERSION_PATCH(props.driverVersion), gs, xfb, xfb && xf.geometryStreams, xfb ? xp.maxTransformFeedbackStreams : 0,
           xfb ? xp.transformFeedbackQueries : 0);
    if (streams && xp.maxTransformFeedbackStreams < 2) streams = 0;
    uint32_t nq = 8;
    VkQueueFamilyProperties qf[8];
    vkGetPhysicalDeviceQueueFamilyProperties(pd, &nq, qf);
    for (qfam = 0; qfam < nq && !(qf[qfam].queueFlags & VK_QUEUE_GRAPHICS_BIT); qfam++);
    float prio = 1;
    VkDeviceQueueCreateInfo qci = {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, 0, 0, qfam, 1, &prio};
    VkPhysicalDeviceFeatures en = {0};
    en.geometryShader = gs;
    VkPhysicalDeviceTransformFeedbackFeaturesEXT xen = {VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TRANSFORM_FEEDBACK_FEATURES_EXT};
    xen.transformFeedback = xfb;
    xen.geometryStreams = streams;
    const char *names[] = {VK_EXT_TRANSFORM_FEEDBACK_EXTENSION_NAME};
    VkDeviceCreateInfo dci = {VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, xfb ? &xen : 0, 0, 1, &qci, 0, 0, xfb ? 1 : 0, names, &en};
    CK(vkCreateDevice(pd, &dci, 0, &dev));
    vkGetDeviceQueue(dev, qfam, 0, &q);
    VkCommandPoolCreateInfo pci = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, 0, 0, qfam};
    CK(vkCreateCommandPool(dev, &pci, 0, &pool));
    if (xfb) {
        BindXfb = (void *)vkGetDeviceProcAddr(dev, "vkCmdBindTransformFeedbackBuffersEXT");
        BeginXfb = (void *)vkGetDeviceProcAddr(dev, "vkCmdBeginTransformFeedbackEXT");
        EndXfb = (void *)vkGetDeviceProcAddr(dev, "vkCmdEndTransformFeedbackEXT");
        BeginQI = (void *)vkGetDeviceProcAddr(dev, "vkCmdBeginQueryIndexedEXT");
        EndQI = (void *)vkGetDeviceProcAddr(dev, "vkCmdEndQueryIndexedEXT");
    }
    target();
    VkPipelineLayoutCreateInfo plci = {VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    VkPipelineLayout pl;
    CK(vkCreatePipelineLayout(dev, &plci, 0, &pl));
    int fails = 0;
    if (gs) fails += !case_gs(pl, repeat); else printf("RESULT gs       UNSUPPORTED\n");
    if (xfb) fails += !case_xfb(pl, repeat); else printf("RESULT xfb      UNSUPPORTED\n");
    if (gs && xfb) fails += !case_gsxfb(pl, repeat); else printf("RESULT gsxfb    UNSUPPORTED\n");
    if (gs && streams) fails += !case_streams(pl, repeat); else printf("RESULT streams  UNSUPPORTED\n");
    vkDeviceWaitIdle(dev);
    printf("DONE %d failed\n", fails);
    return fails ? 1 : 0;
}
