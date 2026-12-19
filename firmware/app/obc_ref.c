#include "obc_ref.h"
#include "obc_platform.h"
#include "platform.h"
#include <errno.h>

enum { CLK=9, DATA=10, CE=12, LE=13 };
static const unsigned pins[]={CE,CLK,DATA,LE};

static int drive(unsigned pin, unsigned level)
{
    gpio_set_value(pin,level);
    udelay(1);
    return obc_pad(pin)!=(int)level;
}

static int latch(uint32_t word)
{
    if (drive(LE,0) || drive(CLK,0)) return -EIO;
    for (int bit=23;bit>=0;--bit)
        if (drive(DATA,(word>>bit)&1u) || drive(CLK,1) || drive(CLK,0)) return -EIO;
    return drive(LE,1) || drive(LE,0) || drive(DATA,0) ? -EIO : 0;
}

int obc_ref_init(void)
{
    for (unsigned i=0;i<4;++i)
        if ((obc_read32(0xf8000700u+4u*pins[i])&0xeffu)!=0x600u) return -ENODEV;
    for (unsigned i=0;i<4;++i) {
        gpio_set_value(pins[i],0);
        gpio_direction(pins[i],1);
        if (drive(pins[i],0)) goto fault;
    }
    if (drive(CE,0) || latch(0x192u) || latch(0x100004u) || latch(0x401u) || drive(CE,0)) goto fault;
    return 0;
fault:
    for (unsigned i=0;i<4;++i) gpio_set_value(pins[i],0);
    return -EIO;
}
