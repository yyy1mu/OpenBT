#include "obc_safe.h"
#include "obc_platform.h"
#include <errno.h>
#define GPIO 0xe000a000u
#define CTRL 0x43c20000u
#define MASK_LOW (GPIO+0x10u)
#define OUTPUT (GPIO+0x48u)
#define DIR (GPIO+0x284u)
#define ENABLE (GPIO+0x288u)
#define PERIOD (CTRL+4u)
#define HIGH (CTRL+8u)
#define CLOCK (CTRL+12u)
#define BOARD_HZ 100000000u
#define FULL (BOARD_HZ/25000u)

int obc_safe_check(void)
{
    if ((obc_read32(OUTPUT)&1u) || !(obc_read32(DIR)&1u) || !(obc_read32(ENABLE)&1u)) return -EIO;
    if (obc_read32(CLOCK)!=BOARD_HZ || obc_read32(PERIOD)!=FULL || obc_read32(HIGH)!=FULL) return -EIO;
    return 0;
}

int obc_safe_init(void)
{
    obc_write32(MASK_LOW,0xfffe0000u);
    if (obc_read32(OUTPUT)&1u) return -EIO;
    obc_write32(DIR,obc_read32(DIR)|1u);
    obc_write32(ENABLE,obc_read32(ENABLE)|1u);
    if (obc_read32(CLOCK)!=BOARD_HZ) return -EIO;
    obc_write32(PERIOD,FULL);
    obc_write32(HIGH,FULL);
    return obc_safe_check();
}
