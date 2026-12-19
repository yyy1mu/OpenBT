#include "obc_session_test.h"
#include "obc_platform.h"
#include <string.h>
#include <errno.h>
#include "obc_clock.h"

uint32_t obc_bist_diag[4];
uint32_t obc_bist_before_shutdown;

int obc_bist_start(void)
{
    int rc=obc_clock_check();
    if (rc) return rc;
    if (obc_read32(0x43c20010u)) return -EIO;
    obc_write32(0x43c20010u,0x42535431u);
    for (unsigned i=0;i<16384;i++) {
        uint32_t status=obc_read32(0x43c20010u);
        if (!status) continue;
        if (status!=0xc6e2016cu) return -EIO;
        return obc_clock_check();
    }
    return -ETIMEDOUT;
}

void obc_session_test(uint8_t report[8])
{
    memset(report,0,8);
    report[4]=1;
    uint32_t start=(uint32_t)obc_timer_ticks();
    uint32_t first=obc_read32(0x43c20010u),bist=first,reads=1;
    while (!(bist&0x800000u) && reads<16384) {
        bist=obc_read32(0x43c20010u);
        ++reads;
    }
    obc_bist_diag[3]=(uint32_t)obc_timer_ticks()-start;
    obc_bist_diag[0]=first;
    obc_bist_diag[1]=bist;
    obc_bist_diag[2]=reads;
    if (bist!=0xc6e2016cu) return;
    report[4]=2;
    if (obc_read32(0x43c2002cu)!=32u || obc_read32(0x43c20170u)) return;
    report[0]=25;
    report[4]=0;
}
