#include "obc_platform.h"
#include "obc_window.h"
#define BASE 0x43c50000u
#define READ(offset) obc_read32(BASE+(offset))

static int current(uint32_t task)
{
    return READ(0x18)==0xe0000006u && READ(0x1c)==task;
}

enum obc_window_result obc_window_sample(uint32_t task, int (*cancel)(void), uint8_t *slot, uint32_t *observation)
{
    if (!task || !slot || !observation) return WINDOW_INVALID;
    uint64_t start=obc_timer_ticks();
    int requested=0;
    for (unsigned i=0;i<8192;i++) {
        if (cancel && cancel()) return WINDOW_CANCELLED;
        if (obc_timer_ticks()-start>=OBC_TICKS_PER_SECOND/500u) return WINDOW_TIMEOUT;
        if (!current(task)) return WINDOW_STALE;
        uint32_t status=READ(0x20);
        if (status>7) return WINDOW_INVALID;
        if (!requested) {
            if (status!=4 && status!=6) continue;
            if (cancel && cancel()) return WINDOW_CANCELLED;
            obc_write32(BASE+0x20,1);
            requested=1;
            continue;
        }
        if (status&1) continue;
        if (status!=6 || READ(0x24)!=task) return WINDOW_STALE;
        uint32_t word=READ(0x1a4);
        uint32_t observed=READ(0x10c);
        if (READ(0x20)!=6 || READ(0x24)!=task || !current(task)) return WINDOW_STALE;
        if (cancel && cancel()) return WINDOW_CANCELLED;
        if (obc_timer_ticks()-start>=OBC_TICKS_PER_SECOND/500u) return WINDOW_TIMEOUT;
        if ((word&~7u)!=0x534c0208u || (word&7)==6) return WINDOW_INVALID;
        *slot=word&7;
        *observation=observed;
        return WINDOW_OK;
    }
    return WINDOW_TIMEOUT;
}
