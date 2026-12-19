#include "obc_platform.h"
#include "xil_io.h"
#include "xtime_l.h"

_Static_assert(COUNTS_PER_SECOND == OBC_TICKS_PER_SECOND, "wrong global timer frequency");

uint32_t obc_read32(uintptr_t address)
{
    return Xil_In32(address);
}

uint64_t obc_timer_ticks(void)
{
    XTime value;
    XTime_GetTime(&value);
    return value;
}

void obc_write32(uintptr_t address, uint32_t value)
{
    Xil_Out32(address, value);
}
