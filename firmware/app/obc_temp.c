#include "obc_temp.h"
#include "obc_safe.h"
#include "obc_platform.h"
#include "board_monitor.h"
#include <errno.h>
static int fault=-ENODEV;
static uint64_t last;
static int sample(void)
{
    int32_t mc=0;
    int rc=obc_sensor_read(&mc);
    if (!rc && (mc < -40000 || mc >= 80000)) rc=-ERANGE;
    last=obc_timer_ticks();
    return rc;
}
int obc_temp_start(void)
{
    fault=obc_sensor_init();
    if (!fault) fault=sample();
    return fault;
}
void board_monitor_service(void)
{
    if (fault) return;
    uint64_t age=obc_timer_ticks()-last;
    if (age<OBC_TICKS_PER_SECOND/10u) return;
    fault=age>5ULL*OBC_TICKS_PER_SECOND/2u ? -ETIMEDOUT : sample();
    if (fault && obc_safe_init()) fault=-EIO;
}
int obc_temp_check(void)
{
    board_monitor_service();
    return fault;
}
