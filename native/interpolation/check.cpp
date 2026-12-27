// Drops every other frame of raw 4:2:0 video, makes it again and compares.
//   opx_interp_check MODEL WEIGHTS WIDTH HEIGHT PIXFMT(yuv420p|yuv420p10le|nv12|p010le) FILE [MIN_PSNR]
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "opx_interp.h"

int main(int argc, char **argv) {
    if (argc < 7) return 2;
    const int w = atoi(argv[3]), h = atoi(argv[4]);
    const char *format = argv[5];
    const bool packed = !strcmp(format, "nv12") || !strcmp(format, "p010le");
    const bool deep = strstr(format, "10");
    const int bytes = deep ? 2 : 1, shift = !strcmp(format, "p010le") ? 6 : 0;
    opx_interp_config config = {argv[1], argv[2], w, h, deep ? 10 : 8, shift, 0, 0};
    char error[200] = "";
    auto now = [] { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); };
    double start = now();
    opx_interp *ctx = opx_interp_create(&config, error, sizeof(error));
    if (!ctx) { fprintf(stderr, "%s\n", error); return 1; }
    printf("%s: ready in %.0f ms\n", opx_interp_device(ctx), now() - start);

    const size_t luma = (size_t)w * h * bytes, chroma = (size_t)((w + 1) / 2) * ((h + 1) / 2) * bytes;
    std::vector<uint8_t> frames[3], made(luma + 2 * chroma);
    auto view = [&](std::vector<uint8_t> &f) {
        opx_interp_frame v = {};
        v.plane[0] = f.data(); v.stride[0] = w * bytes;
        v.plane[1] = f.data() + luma; v.stride[1] = (w + 1) / 2 * bytes * (packed ? 2 : 1);
        if (!packed) { v.plane[2] = f.data() + luma + chroma; v.stride[2] = v.stride[1]; }
        return v;
    };
    FILE *file = fopen(argv[6], "rb");
    if (!file) return 1;
    double error_sum[2] = {}, push = 0, render = 0, worst = 0;
    int count = 0, read = 0;
    for (;; read++) {
        std::vector<uint8_t> &f = frames[read & 1];
        f.resize(luma + 2 * chroma);
        if (fread(f.data(), 1, f.size(), file) != f.size()) break;
        if (read & 1) continue;
        opx_interp_frame in = view(f), out = view(made);
        double t = now();
        if (opx_interp_push(ctx, &in)) { fprintf(stderr, "push failed\n"); return 1; }
        push += now() - t;
        if (!read) continue;
        t = now();
        if (opx_interp_render(ctx, 0.5f, &out)) { fprintf(stderr, "render failed\n"); return 1; }
        t = now() - t;
        render += t;
        if (count++) worst = std::max(worst, t);
        for (int part = 0; part < 2; part++) {
            const size_t from = part ? luma / bytes : 0, to = (part ? luma + 2 * chroma : luma) / bytes;
            double sum = 0;
            for (size_t i = from; i < to; i++) {
                double d = deep ? ((int)((uint16_t *)made.data())[i] - ((uint16_t *)frames[1].data())[i]) / 4.0 / (1 << shift)
                                : (int)made[i] - frames[1][i];
                sum += d * d;
            }
            error_sum[part] += sum / (to - from);
        }
    }
    opx_interp_destroy(ctx);
    if (!count) return 1;
    double psnr[2];
    for (int i = 0; i < 2; i++) psnr[i] = 10 * log10(255 * 255 / (error_sum[i] / count));
    printf("%s %s: %d frames, push %.1f ms, render %.1f ms (worst %.1f), PSNR Y %.2f UV %.2f\n", argv[1], format, count,
           push / (read / 2 + read % 2), render / count, worst, psnr[0], psnr[1]);
    return argc > 7 && psnr[0] < atof(argv[7]);
}
