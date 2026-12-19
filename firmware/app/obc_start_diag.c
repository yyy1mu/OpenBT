#include "obc_start_diag.h"
#include "obc_platform.h"

struct obc_start_diag obc_start_diag;

void obc_diag_begin(uint32_t task)
{
    if(!obc_start_diag.armed || !task || obc_start_diag.task)return;
    obc_start_diag.task=task;
    obc_start_diag.stage=SC_SNAPSHOT;
    obc_start_diag.since=obc_timer_ticks();
}

static void record_time(struct obc_start_diag *d)
{
    uint64_t now=obc_timer_ticks(),elapsed=now-d->since;
    unsigned index;
    d->since=now;
    switch(d->stage){
    case SC_SNAPSHOT:index=WAIT_SNAPSHOT;break;
    case SC_HANDOFF:index=WAIT_HANDOFF;break;
    case SC_QUERY:index=WAIT_QUERY;break;
    case SC_MODE:index=WAIT_MODE;break;
    default:return;
    }
    d->ticks[index]=elapsed>UINT32_MAX?UINT32_MAX:(uint32_t)elapsed;
}

void obc_diag_stage(enum obc_start_step next)
{
    struct obc_start_diag *d=&obc_start_diag;
    if(!d->task || d->closed)return;
    record_time(d);
    d->stage=next;
}

void obc_diag_finish(int error)
{
    struct obc_start_diag *d=&obc_start_diag;
    if(!d->task || d->closed)return;
    record_time(d);
    d->error=error;
    if(error)d->first_fault=obc_read32(0x43c2017cu);
    else d->stage=SC_QUEUED;
    d->closed=1;
}

static void put_word(uint8_t *out,uint32_t value)
{
    for(unsigned i=0;i<4;i++)out[i]=(uint8_t)(value>>(8*i));
}

uint8_t obc_air_start_report(uint32_t stream,uint32_t task,uint8_t out[OBC_START_REPORT_SIZE])
{
    const struct obc_start_diag *d=&obc_start_diag;
    if(!out)return 18;
    if(!stream || !task || stream!=d->stream || task!=d->task || !d->closed)return 12;
    out[0]=0x10u|d->stage|(d->tx_rearmed?0x80u:0u);
    put_word(out+1,(uint32_t)d->error);
    put_word(out+5,d->first_fault);
    for(unsigned i=0;i<4;i++){
        put_word(out+9+4*i,d->ticks[i]);
        put_word(out+25+4*i,d->polls[i]);
    }
    out[41]=d->snapshot;out[42]=d->cfg;out[43]=d->probe;out[44]=d->query;out[45]=d->mode;
    return 0;
}
