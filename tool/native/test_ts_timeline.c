#include <assert.h>
#include "opx_ts_timeline.h"

static void close_timeline(struct opx_ts_timeline *t)
{
    free(t->epochs);
    free(t->keys);
    *t = (struct opx_ts_timeline){0};
}

int main(void)
{
    struct opx_ts_timeline t = {0};
    assert(!opx_ts_key_at_time(&t, 5));
    assert(opx_ts_observe(&t, 100, 1.4, .04) == 0);
    for (int i = 1; i < 175; i++)
        assert(opx_ts_observe(&t, 100 + i * 188, 1.4 + i * .04, .04) == 0);
    assert(t.count == 1);
    // A segment starts at raw 31.4s after seven seconds of media.
    assert(opx_ts_observe(&t, 40000, 31.4, .04) == 1);
    assert(fabs(t.frontier_end - 8.44) < .000001);
    assert(fabs(opx_ts_epoch_at_pos(&t, 40000)->offset + 23) < .000001);
    assert(opx_ts_epoch_at_pos(&t, 39999)->offset == 0);
    // Cache replay/backward seek must leave the index unchanged.
    assert(opx_ts_observe(&t, 100, 1.4, .04) == 0);
    assert(t.count == 2);
    assert(opx_ts_observe(&t, 40188, 31.44, .04) == 0);
    // A second backward clock reset creates another continuous epoch.
    assert(opx_ts_observe(&t, 50000, 2, .04) == 1);
    assert(fabs(t.frontier_end - 8.52) < .000001);
    assert(t.count == 3);
    assert(opx_ts_add_key(&t, 100, 1.4) == 0);
    assert(opx_ts_add_key(&t, 40000, 8.4) == 0);
    assert(opx_ts_add_key(&t, 100, 1.4) == 0);
    assert(t.key_count == 2);
    assert(opx_ts_key_at_time(&t, 7)->pos == 100);
    assert(opx_ts_key_at_time(&t, 9)->pos == 40000);
    // Missing timestamps/positions cannot poison the index.
    assert(opx_ts_observe(&t, -1, 999, .04) == 0);
    assert(opx_ts_observe(&t, 60000, NAN, .04) == 0);
    assert(t.count == 3);
    close_timeline(&t);
    // Large but continuous absolute timestamps are preserved.
    assert(opx_ts_observe(&t, 188, 3600, .04) == 0);
    assert(t.epochs[0].offset == 0);
    close_timeline(&t);
    return 0;
}
