#include "obc_clock.h"
#include "obc_platform.h"
#include "obc_map.h"
#include <errno.h>

#define CLOCK_ABI 0x4f424301u
#define CLOCK_READY 1u
#define CLOCK_QUALIFIED 2u
#define CLOCK_STALLED 4u
#define CLOCK_CONFLICT 8u
#define CLOCK_CONFIRM_TICKS ((OBC_TICKS_PER_SECOND + 499999u) / 500000u)
#define CLOCK_LIMIT_TICKS ((OBC_TICKS_PER_SECOND + 999u) / 1000u)

static int read_status(void)
{
    uint32_t status = obc_read32(OBC_CLOCK_BASE + 4u);
    if (status & CLOCK_CONFLICT) return -EACCES;
    if (status & CLOCK_STALLED) return -ETIMEDOUT;
    if (status & ~(CLOCK_READY | CLOCK_QUALIFIED)) return -EIO;
    return status == (CLOCK_READY | CLOCK_QUALIFIED) ? 0 : -EAGAIN;
}

int obc_clock_check(void)
{
    if (obc_read32(OBC_CLOCK_BASE) != CLOCK_ABI) return -ENODEV;
    int rc = read_status();
    if (rc) return rc;
    uint64_t start = obc_timer_ticks();
    for (unsigned polls = 0; polls < 4096; ++polls) {
        uint64_t elapsed = obc_timer_ticks() - start;
        if (elapsed >= CLOCK_LIMIT_TICKS) return -ETIMEDOUT;
        rc = read_status();
        if (rc) return rc;
        if (elapsed >= CLOCK_CONFIRM_TICKS)
            return obc_timer_ticks() - start < CLOCK_LIMIT_TICKS ? 0 : -ETIMEDOUT;
    }
    return -ETIMEDOUT;
}
