#include "obc_air_link.h"
#include "obc_start_diag.h"
#include "obc_platform.h"
#include <errno.h>
#define BASE 0x43c50000u
#define READ(offset) obc_read32(BASE+(offset))
#include <string.h>

static int active(uint32_t task)
{
    return READ(0x18)==0xe0000006u && READ(0x1c)==task;
}

int obc_air_snapshot(uint32_t task,int (*cancel)(void),struct obc_air_link *out)
{
    if (!out) return -EINVAL;
    *out=(struct obc_air_link){0};
    if (!task || !cancel) return -EINVAL;
    uint64_t start=obc_timer_ticks();
    int requested=0;
    for (unsigned i=0;i<8192;i++) {
        if (cancel()) return -ECANCELED;
        if (obc_timer_ticks()-start>=OBC_TICKS_PER_SECOND/500u) return -ETIMEDOUT;
        if (!active(task)) return -ESTALE;
        uint32_t status=READ(0x20);
        if(obc_start_diag.stage==SC_SNAPSHOT && !obc_start_diag.closed){
            obc_start_diag.polls[WAIT_SNAPSHOT]=i+1;
            obc_start_diag.snapshot=(uint8_t)status;
        }
        if (status>7) return -EPROTO;
        if (status&1) continue;
        if (!requested) {
            if (status!=4 && status!=6) continue;
            obc_write32(BASE+0x20,1);
            requested=1;
            continue;
        }
        if (status!=6 || READ(0x24)!=task) return -ESTALE;
        struct obc_air_link r={.task=task,.flags=READ(0x28)};
        if ((r.flags&3u)==2u) return -EPROTO;
        r.tx_sense=(obc_read32(0x43c20154u)>>5)&1u;
        r.id1_valid=READ(0x100)==0x49440101u;
        if (r.id1_valid) r.id1_diag=READ(0x104);
        if (r.flags&1u) {
            uint32_t addr=READ(0x2c),upper=READ(0x30);
            uint8_t address[6]={addr,addr>>8,addr>>16,addr>>24,upper,upper>>8};
            if (!obc_air_peer || memcmp(address,obc_air_peer,6)) return -EACCES;
            uint32_t cod=READ(0x78);
            if ((cod>>24)==128u) r.cod=cod&0xffffffu;
            r.clock=READ(0x34);
            if (!(upper>>16) || (upper>>16)>7 || r.clock>>26) return -EPROTO;
            r.lt=upper>>16;
            r.stamp=READ(0x38);
            r.stamp|=(uint64_t)READ(0x3c)<<32;
        }
        if (r.flags&2u) {
            r.epoch=READ(0x9c);
            r.tag=READ(0x40);
            uint32_t channel=READ(0x44),reply=READ(0x50);
            if (channel>78 || r.tag>>28 || (reply>>8)!=0x4e0101u) return -EPROTO;
            r.channel=channel;
            r.reply=reply&255u;
            if (!r.epoch || READ(0x9c)!=r.epoch) return -ESTALE;
        }
        if (READ(0x20)!=6 || READ(0x24)!=task || !active(task)) return -ESTALE;
        if (cancel()) return -ECANCELED;
        if (obc_timer_ticks()-start>=OBC_TICKS_PER_SECOND/500u) return -ETIMEDOUT;
        *out=r;
        return 0;
    }
    return -ETIMEDOUT;
}

int obc_air_page_snapshot(uint32_t task,int (*cancel)(void),struct obc_air_link *last)
{
    if (!last) return -EINVAL;
    if (last->task && last->task!=task) return -ESTALE;
    struct obc_air_link sample;
    int rc=obc_air_snapshot(task,cancel,&sample);
    if (rc) return rc;
    if ((last->flags&1u) && (!(sample.flags&1u) || sample.stamp!=last->stamp)) return -ESTALE;
    if (last->task==task) sample.tx_sense|=last->tx_sense;
    *last=sample;
    return 0;
}
