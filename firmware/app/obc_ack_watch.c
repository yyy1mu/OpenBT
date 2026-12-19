#include "obc_ack_watch.h"
#include "obc_platform.h"
#include <string.h>

#define RADIO 0x43c50000u
#define READ(offset) obc_read32(RADIO+(offset))
#define PERIOD ((OBC_TICKS_PER_SECOND+19999u)/20000u)
enum { ROUTE=1, INVALID=2, COUNTERS=4, LATE=8, PENDING=16, CLOCK=32 };

static int active(const struct obc_ack_watch *w)
{
    return READ(0x18)==0xe0000006u && READ(0x1c)==w->task && READ(0x9c)==w->epoch;
}

static unsigned capture(struct obc_ack_watch *w,int baseline)
{
    if(READ(0x24)!=w->task)return ROUTE;
    uint32_t seq=READ(0x124);
    if((seq>>4)!=1 || (baseline && (seq&12u)) || (READ(0x28)&3u)!=3)return INVALID;
    uint32_t health=READ(0x74);
    if(!(health&(1u<<25)))return INVALID;
    if(health&(1u<<28))return COUNTERS;
    uint32_t sync=READ(0x58),reply=READ(0x5c),slot=READ(0x60);
    uint16_t v[8]={sync,sync>>16,reply,reply>>16,slot,slot>>16,READ(0xb8)>>16,READ(0xc0)};
    if(READ(0x20)!=6 || READ(0x24)!=w->task || !active(w))return ROUTE;
    for(unsigned i=0;i<8;i++)if(v[i]==UINT16_MAX || v[i]<w->counts[i])return COUNTERS;
    if(baseline){
        memcpy(w->base,v,sizeof v);
    }else{
        uint64_t now=obc_timer_ticks();
        if(now<w->issued)return CLOCK;
        uint64_t latency=now-w->issued;
        if(latency>w->latency)w->latency=latency;
        if(latency>=2u*PERIOD)return LATE;
        if(now-w->last>w->gap)w->gap=now-w->last;
        w->last=w->issued;
        unsigned busy=(seq>>2)&1u;
        w->edges+=busy && !w->was_busy;
        w->was_busy=busy;
        w->busy+=busy;
        w->occupied+=(seq>>3)&1u;
        w->samples++;
    }
    memcpy(w->counts,v,sizeof v);
    return 0;
}

void obc_ack_watch_poll(struct obc_ack_watch *w,uint32_t task,uint32_t epoch,uint64_t deadline)
{
    if(w->closed || w->flags || !task || !epoch)return;
    uint64_t now=obc_timer_ticks();
    if(now>=deadline)return;
    if(!w->task){
        w->task=task;w->epoch=epoch;w->start=w->last=now;
        if(!active(w))w->flags=ROUTE;
        else if(READ(0x120)!=0x53510101u || READ(0x20)!=6)w->flags=INVALID;
        // START already latched a verified clear snapshot. Its drain may still be outstanding.
        else w->flags=capture(w,1);
        return;
    }
    if(task!=w->task || epoch!=w->epoch){w->flags=ROUTE;return;}
    if(now<w->last || (w->pending && now<w->issued)){w->flags=CLOCK;return;}
    if(!w->pending && w->samples && now-w->last<PERIOD)return;
    if(!active(w)){w->flags=ROUTE;return;}
    uint32_t status=READ(0x20);
    if(w->pending){
        if(status==5 || status==7){
            if(now-w->issued>=2u*PERIOD){w->flags=LATE;w->pending=0;}
            return;
        }
        w->pending=0;
        w->flags=status==6 ? capture(w,0) : INVALID;
        return;
    }
    if(status!=6){w->flags=INVALID;return;}
    obc_write32(RADIO+0x20,1);
    w->issued=now;w->pending=1;
}

void obc_ack_watch_end(struct obc_ack_watch *w)
{
    if(!w->task || w->closed)return;
    w->closed=1;
    if(w->pending)w->flags|=PENDING;
    w->end=obc_timer_ticks();
    if(w->end<w->last || w->end-w->start>UINT32_MAX)w->flags|=CLOCK;
    else if(w->end-w->last>w->gap)w->gap=w->end-w->last;
}

static uint32_t micros(uint64_t ticks)
{
    if(ticks>UINT32_MAX)return UINT32_MAX;
    return (ticks*1000000u+OBC_TICKS_PER_SECOND-1)/OBC_TICKS_PER_SECOND;
}

void obc_ack_watch_pack(const struct obc_ack_watch *w,uint8_t out[OBC_ACK_REPORT_SIZE])
{
    _Static_assert(OBC_ACK_REPORT_SIZE==44,"ack watch layout");
    uint32_t us=micros(w->latency);
    const uint32_t fields[]={micros(w->end-w->start),micros(w->gap),w->samples,w->busy,w->edges,w->occupied};
    out[0]=1;out[1]=w->flags;
    if(us>UINT16_MAX)us=UINT16_MAX;
    out[2]=us;out[3]=us>>8;
    for(unsigned i=0;i<6;i++)for(unsigned j=0;j<4;j++)out[4+4*i+j]=fields[i]>>(8*j);
    for(unsigned i=0;i<8;i++){
        unsigned delta=w->counts[i]-w->base[i];
        out[28+2*i]=delta;out[29+2*i]=delta>>8;
    }
}
