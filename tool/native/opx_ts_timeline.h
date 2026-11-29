/* MPEG-TS discontinuity epochs, shared by playback and seek indexing.
 * SPDX-License-Identifier: LGPL-2.1-or-later */
#ifndef OPX_TS_TIMELINE_H
#define OPX_TS_TIMELINE_H
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

struct opx_ts_epoch {
    int64_t pos;
    double start;
    double offset;
};

struct opx_ts_timeline {
    struct opx_ts_epoch *epochs;
    size_t count;
    int64_t frontier_pos;
    double frontier_raw;
    double frontier_end;
    double frontier_step;
    int eof;
    struct opx_ts_epoch *keys;
    size_t key_count;
};

/* Only monotonically new packets of the primary A/V stream extend the index.
 * Re-reading a cached range must never create a new discontinuity. */
static int opx_ts_observe(struct opx_ts_timeline *t, int64_t pos,
                          double dts, double duration)
{
    if (pos < 0 || !isfinite(dts)) return 0;
    if (t->count && pos <= t->frontier_pos) return 0;
    double offset = t->count ? t->epochs[t->count - 1].offset : 0;
    double step = duration > 0 && duration < 1 ? duration : .04;
    double next = dts + offset;
    int discontinuity = t->count && fabs(next - t->frontier_end) > 10;
    if (!t->count || discontinuity) {
        struct opx_ts_epoch *epochs = realloc(t->epochs,
            (t->count + 1) * sizeof(*epochs));
        if (!epochs) return -1;
        t->epochs = epochs;
        if (discontinuity) offset += t->frontier_end - next;
        t->epochs[t->count] = (struct opx_ts_epoch){
            .pos = t->count ? pos : 0,
            .start = dts + offset,
            .offset = offset,
        };
        t->count++;
    }
    t->frontier_pos = pos;
    t->frontier_raw = dts;
    t->frontier_end = dts + offset + step;
    t->frontier_step = step;
    return discontinuity;
}

static const struct opx_ts_epoch *opx_ts_epoch_at_pos(
    const struct opx_ts_timeline *t, int64_t pos)
{
    if (!t->count) return NULL;
    size_t i = t->count - 1;
    while (i && pos >= 0 && t->epochs[i].pos > pos) i--;
    return &t->epochs[i];
}

static int opx_ts_add_key(struct opx_ts_timeline *t, int64_t pos, double time)
{
    if (pos < 0 || !isfinite(time) ||
        (t->key_count && pos <= t->keys[t->key_count - 1].pos)) return 0;
    struct opx_ts_epoch *keys = realloc(t->keys, (t->key_count + 1) * sizeof(*keys));
    if (!keys) return -1;
    t->keys = keys;
    t->keys[t->key_count++] = (struct opx_ts_epoch){.pos = pos, .start = time};
    return 0;
}

static const struct opx_ts_epoch *opx_ts_key_at_time(
    const struct opx_ts_timeline *t, double time)
{
    if (!t->key_count) return NULL;
    size_t i = t->key_count - 1;
    while (i && t->keys[i].start > time) i--;
    return &t->keys[i];
}
#endif
