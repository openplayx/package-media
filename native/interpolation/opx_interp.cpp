#include "opx_interp.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <vector>

#include "command.h"
#include "embedded.h"
#include "gpu.h"
#include "net.h"
#include "pipeline.h"
#include "rife_ops.h"

DEFINE_LAYER_CREATOR(Warp)

namespace {

struct Model {
    const char *name;
    const char *param;
    int alignment; // of the input size
};
const Model models[] = {
    {"rife-v4.6", rife_v4_6_param, 32},
    {"rife-v4.25", rife_v4_25_param, 64},
};

std::mutex instance_mutex;
int instance_users;

// ncnn's Vulkan instance, shared by all contexts.
struct Instance {
    bool ok;
    Instance() {
        std::lock_guard<std::mutex> lock(instance_mutex);
        ok = instance_users > 0 || ncnn::create_gpu_instance() == 0;
        if (ok) instance_users++;
    }
    ~Instance() {
        std::lock_guard<std::mutex> lock(instance_mutex);
        if (ok && --instance_users == 0) ncnn::destroy_gpu_instance();
    }
};

ncnn::vk_constant_type constant(int v) { ncnn::vk_constant_type c; c.i = v; return c; }
ncnn::vk_constant_type constant(float v) { ncnn::vk_constant_type c; c.f = v; return c; }

// The GPU to use, or NULL and why there is none.
ncnn::VulkanDevice *find_device(const Instance &instance, const char *&problem) {
    problem = "Vulkan is not available";
    if (!instance.ok) return nullptr;
    const int index = ncnn::get_default_gpu_index();
    problem = "no hardware Vulkan GPU";
    // 0 discrete, 1 integrated; the rest is virtual or software.
    if (index < 0 || ncnn::get_gpu_info(index).type() > 1) return nullptr;
    problem = "the GPU lacks 8 or 16 bit storage";
    const ncnn::GpuInfo &info = ncnn::get_gpu_info(index);
    if (!info.support_fp16_storage() || !info.support_int8_storage()) return nullptr;
    problem = "cannot use the GPU";
    return ncnn::get_gpu_device(index);
}

ncnn::VkMat area(int w, int h) {
    ncnn::VkMat size;
    size.dims = 3; size.w = w; size.h = h; size.d = 1; size.c = 1; size.elempack = 1;
    return size;
}

} // namespace

struct opx_interp {
    Instance instance; // first: released last
    opx_interp_config config{};
    int padded_w = 0, padded_h = 0, chroma_w = 0, chroma_h = 0, frames = 0;
    size_t bytes = 1; // per sample
    bool failed = false;
    ncnn::VulkanDevice *device = nullptr;
    ncnn::VkAllocator *blob = nullptr, *staging = nullptr;
    ncnn::Option opt;
    std::unique_ptr<ncnn::Net> net;
    std::unique_ptr<ncnn::Pipeline> from_yuv, to_yuv, fill;
    ncnn::VkMat previous, current;

    ~opx_interp() {
        previous.release();
        current.release();
        from_yuv.reset(); to_yuv.reset(); fill.reset(); net.reset();
        if (blob) device->reclaim_blob_allocator(blob);
        if (staging) device->reclaim_staging_allocator(staging);
    }

    const char *open(const Model &model);
    bool upload(const opx_interp_frame &frame);
    bool interpolate(float position, const opx_interp_frame &out);

    std::unique_ptr<ncnn::Pipeline> pipeline(const char *source, bool sized) {
        std::vector<uint32_t> spirv;
        if (ncnn::compile_spirv_module(source, opt, spirv) != 0) return nullptr;
        std::unique_ptr<ncnn::Pipeline> result(new ncnn::Pipeline(device));
        result->set_optimal_local_size_xyz(16, 16, 1);
        std::vector<ncnn::vk_specialization_type> specializations(sized ? 1 : 0);
        if (sized) specializations[0].i = bytes == 2;
        if (result->create(spirv.data(), spirv.size() * 4, specializations) != 0) return nullptr;
        return result;
    }
    int samples() const { return config.width * config.height + chroma_w * chroma_h * 2; }
    float unit() const { return float(1 << (config.bits - 8 + config.shift)); }
    float maximum() const { return float(((1 << config.bits) - 1) << config.shift); }
    float black() const { return config.full_range ? 0 : 16 * unit(); }
    float luma_range() const { return config.full_range ? maximum() : 219 * unit(); }
    float chroma_range() const { return config.full_range ? maximum() : 224 * unit(); }
    float kr() const { return config.bt601 ? 0.299f : 0.2126f; }
    float kb() const { return config.bt601 ? 0.114f : 0.0722f; }
};

const char *opx_interp::open(const Model &model) {
    const char *problem;
    device = find_device(instance, problem);
    if (!device) return problem;

    chroma_w = (config.width + 1) / 2;
    chroma_h = (config.height + 1) / 2;
    bytes = config.bits > 8 ? 2 : 1;
    padded_w = (config.width + model.alignment - 1) / model.alignment * model.alignment;
    padded_h = (config.height + model.alignment - 1) / model.alignment * model.alignment;
    blob = device->acquire_blob_allocator();
    staging = device->acquire_staging_allocator();
    opt.num_threads = 1;
    opt.use_vulkan_compute = true;
    opt.use_fp16_packed = opt.use_fp16_storage = true;
    opt.use_fp16_arithmetic = false; // no faster, and less exact
    opt.use_int8_storage = true;
    opt.blob_vkallocator = opt.workspace_vkallocator = blob;
    opt.staging_vkallocator = staging;

    net.reset(new ncnn::Net);
    net->opt = opt;
    net->set_vulkan_device(device);
    net->register_custom_layer("rife.Warp", Warp_layer_creator);
    if (net->load_param_mem(model.param) != 0) return "cannot load the network";
    if (net->load_model(config.model_path) != 0) return "cannot load the model";
    from_yuv = pipeline(from_yuv_comp, true);
    to_yuv = pipeline(to_yuv_comp, true);
    fill = pipeline(fill_comp, false);
    return from_yuv && to_yuv && fill ? nullptr : "cannot compile the shaders";
}

template <typename T> static void interleave(const uint8_t *u, const uint8_t *v, T *out, int n) {
    const T *a = reinterpret_cast<const T *>(u), *b = reinterpret_cast<const T *>(v);
    for (int i = 0; i < n; i++) { out[2 * i] = a[i]; out[2 * i + 1] = b[i]; }
}

template <typename T> static void split(const T *in, uint8_t *u, uint8_t *v, int n) {
    T *a = reinterpret_cast<T *>(u), *b = reinterpret_cast<T *>(v);
    for (int i = 0; i < n; i++) { a[i] = in[2 * i]; b[i] = in[2 * i + 1]; }
}

bool opx_interp::upload(const opx_interp_frame &frame) {
    ncnn::Mat host(samples(), bytes);
    if (host.empty()) return false;
    uint8_t *to = static_cast<uint8_t *>(host.data);
    const size_t row = config.width * bytes;
    for (int y = 0; y < config.height; y++, to += row) memcpy(to, frame.plane[0] + y * frame.stride[0], row);
    for (int y = 0; y < chroma_h; y++, to += chroma_w * 2 * bytes) {
        const uint8_t *u = frame.plane[1] + y * frame.stride[1];
        const uint8_t *v = frame.plane[2] ? frame.plane[2] + y * frame.stride[2] : nullptr;
        if (!v) memcpy(to, u, chroma_w * 2 * bytes);
        else if (bytes == 2) interleave(u, v, reinterpret_cast<uint16_t *>(to), chroma_w);
        else interleave(u, v, to, chroma_w);
    }

    ncnn::VkCompute cmd(device);
    ncnn::VkMat raw, rgb;
    cmd.record_clone(host, raw, opt);
    rgb.create(padded_w, padded_h, 3, (size_t)2u, 1, blob);
    if (raw.empty() || rgb.empty()) return false;
    const float r = kr(), b = kb(), g = 1 - r - b;
    cmd.record_pipeline(from_yuv.get(), {raw, raw, rgb},
        {constant(config.width), constant(config.height), constant(padded_w), constant(padded_h), constant((int)rgb.cstep),
         constant(black()), constant(1 / luma_range()), constant(1 / chroma_range()), constant(128 * unit()),
         constant(2 * (1 - r)), constant(-2 * b * (1 - b) / g), constant(-2 * r * (1 - r) / g), constant(2 * (1 - b))},
        area(padded_w, padded_h));
    if (cmd.submit_and_wait() != 0) return false;
    previous = current;
    current = rgb;
    frames = std::min(frames + 1, 2);
    return true;
}

bool opx_interp::interpolate(float position, const opx_interp_frame &out) {
    ncnn::VkCompute cmd(device);
    ncnn::VkMat time, rgb, raw;
    time.create(padded_w, padded_h, 1, (size_t)2u, 1, blob);
    raw.create(samples(), bytes, 1, blob);
    if (time.empty() || raw.empty()) return false;
    cmd.record_pipeline(fill.get(), {time}, {constant(padded_w), constant(padded_h), constant(position)}, area(padded_w, padded_h));

    ncnn::Extractor extractor = net->create_extractor();
    extractor.set_blob_vkallocator(blob);
    extractor.set_workspace_vkallocator(blob);
    extractor.set_staging_vkallocator(staging);
    if (extractor.input("in0", previous) || extractor.input("in1", current) || extractor.input("in2", time) ||
        extractor.extract("out0", rgb, cmd) || rgb.empty() || rgb.elempack != 1 || rgb.elemsize != 2)
        return false;

    cmd.record_pipeline(to_yuv.get(), {rgb, raw, raw},
        {constant(config.width), constant(config.height), constant(rgb.w), constant(rgb.h), constant((int)rgb.cstep),
         constant(black()), constant(luma_range()), constant(chroma_range()), constant(128 * unit()),
         constant(kr()), constant(kb()), constant(maximum())},
        area(config.width, config.height));
    ncnn::Mat host;
    cmd.record_clone(raw, host, opt);
    if (cmd.submit_and_wait() != 0 || host.empty()) return false;

    const uint8_t *from = static_cast<const uint8_t *>(host.data);
    const size_t row = config.width * bytes;
    for (int y = 0; y < config.height; y++, from += row) memcpy(out.plane[0] + y * out.stride[0], from, row);
    for (int y = 0; y < chroma_h; y++, from += chroma_w * 2 * bytes) {
        uint8_t *u = out.plane[1] + y * out.stride[1];
        uint8_t *v = out.plane[2] ? out.plane[2] + y * out.stride[2] : nullptr;
        if (!v) memcpy(u, from, chroma_w * 2 * bytes);
        else if (bytes == 2) split(reinterpret_cast<const uint16_t *>(from), u, v, chroma_w);
        else split(from, u, v, chroma_w);
    }
    return true;
}

int opx_interp_abi(void) { return OPX_INTERP_ABI; }

int opx_interp_available(void) {
    const Instance instance;
    const char *problem;
    return find_device(instance, problem) != nullptr;
}

opx_interp *opx_interp_create(const opx_interp_config *config, char *error, size_t error_size) {
    const char *problem = "invalid configuration";
    const Model *model = nullptr;
    if (config && config->model && config->model_path && config->width >= 16 && config->height >= 16 &&
        config->bits >= 8 && config->shift >= 0 && config->bits + config->shift <= 16 && (config->bits > 8 || !config->shift)) {
        problem = "unknown model";
        for (const Model &m : models)
            if (!strcmp(m.name, config->model)) model = &m;
    }
    if (model) {
        std::unique_ptr<opx_interp> ctx(new opx_interp);
        ctx->config = *config;
        problem = ctx->open(*model);
        ctx->config.model = ctx->config.model_path = nullptr; // the caller's
        if (!problem) return ctx.release();
    }
    if (error && error_size) snprintf(error, error_size, "%s", problem);
    return nullptr;
}

int opx_interp_push(opx_interp *ctx, const opx_interp_frame *frame) {
    if (ctx->failed) return -1;
    ctx->failed = !ctx->upload(*frame);
    return ctx->failed ? -1 : 0;
}

int opx_interp_render(opx_interp *ctx, float position, const opx_interp_frame *out) {
    if (ctx->failed || ctx->frames < 2) return -1;
    ctx->failed = !ctx->interpolate(position, *out);
    return ctx->failed ? -1 : 0;
}

const char *opx_interp_device(const opx_interp *ctx) { return ctx->device->info.device_name(); }

void opx_interp_destroy(opx_interp *ctx) { delete ctx; }
