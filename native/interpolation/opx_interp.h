// Frame interpolation with RIFE v4 on Vulkan (ncnn), for mpv's vf_interpolate.
//
// A context is used by one thread at a time. A Vulkan error is permanent: the
// device may be lost, so every later call on that context fails too.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#define OPX_INTERP_API __declspec(dllexport)
#else
#define OPX_INTERP_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define OPX_INTERP_ABI 1

typedef struct opx_interp opx_interp;

typedef struct opx_interp_config {
    const char *model;      // "rife-v4.6" or "rife-v4.25"
    const char *model_path; // its weights
    int width, height;
    int bits;               // 8, or 10 to 16 stored in 16 bits
    int shift;              // of those bits: 6 for P010, 0 for yuv420p10
    int bt601;              // matrix: BT.601, else BT.709 (also used for BT.2020)
    int full_range;
} opx_interp_config;

// 4:2:0. With interleaved chroma (NV12, P010) plane 1 holds both and plane 2 is NULL.
typedef struct opx_interp_frame {
    uint8_t *plane[3];
    ptrdiff_t stride[3];
} opx_interp_frame;

OPX_INTERP_API int opx_interp_abi(void);
// 1 with a GPU that can do it. Says nothing about its speed.
OPX_INTERP_API int opx_interp_available(void);
// NULL without a GPU that can do it (software renderers do not count) or when
// loading fails; `error` then says why.
OPX_INTERP_API opx_interp *opx_interp_create(const opx_interp_config *config, char *error, size_t error_size);
// Makes `frame` the newest one; the one before is kept.
OPX_INTERP_API int opx_interp_push(opx_interp *ctx, const opx_interp_frame *frame);
// The picture at 0 < position < 1 between the last two frames.
OPX_INTERP_API int opx_interp_render(opx_interp *ctx, float position, const opx_interp_frame *out);
OPX_INTERP_API const char *opx_interp_device(const opx_interp *ctx);
OPX_INTERP_API void opx_interp_destroy(opx_interp *ctx);

#ifdef __cplusplus
}
#endif
