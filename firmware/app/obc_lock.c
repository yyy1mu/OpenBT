#include "obc_platform.h"
#include "obc_lock.h"
#define BASE 0x43c20000u
#define READ(x) obc_read32(BASE+(x))
#define GUARD 2002u
#define WINDOW 62500u
#define WAIT 65536u

int obc_lock_park(void)
{
    obc_write32(BASE+0x140,0);
    return !(READ(0x140)&1) && (READ(0x154)&39)==7;
}

static enum obc_lock_result stop(struct obc_lock_ticket *t,enum obc_lock_result r)
{
    t->polls=0;
    return obc_lock_park() ? r : LOCK_UNSAFE;
}

enum obc_lock_result obc_lock_begin(struct obc_lock_ticket *t,unsigned target)
{
    t->polls=0;
    if (READ(0x00c)!=100000000 || READ(0x150)!=((WINDOW<<16)|GUARD)) return LOCK_INVALID;
    uint32_t h=READ(0x140), live=READ(0x154);
    if (target>5 || (live&7)==6 || (h&1)) return stop(t,LOCK_INVALID);
    if (live&32) return stop(t,LOCK_UNSAFE);
    t->started=obc_timer_ticks();
    t->expected=((h+65536u)&0xffff0000u)|((live&7)<<4)|(target<<7);
    t->polls=WAIT;
    obc_write32(BASE+0x140,0x4c4b0000u|target);
    return LOCK_PENDING;
}

static int consistent(uint32_t edges,unsigned guard_high,unsigned end_high)
{
    unsigned first=edges&65535,last=edges>>16;
    if (!first) return !last && guard_high && end_high;
    if (first>last || last>WINDOW || end_high!=(last!=WINDOW)) return 0;
    if (!guard_high) return first<=GUARD && last>=GUARD;
    return first!=GUARD && last!=GUARD;
}

enum obc_lock_result obc_lock_poll_raw(struct obc_lock_ticket *t,struct obc_lock_record *out,int cancel,struct obc_lock_record *raw)
{
    if (!t->polls) return LOCK_INVALID;
    if (cancel) return stop(t,LOCK_CANCELLED);
    if (!--t->polls || obc_timer_ticks()-t->started>=OBC_TICKS_PER_SECOND/500u)
        return stop(t,LOCK_TIMEOUT);
    uint32_t h=READ(0x140);
    if ((h&0xffff03fcu)!=t->expected) return stop(t,LOCK_STALE);
    if ((h&3)==1) return LOCK_PENDING;
    if ((h&3)!=2) return stop(t,LOCK_INVALID);
    struct obc_lock_record v;
    v.header=h;
    v.result=READ(0x144);
    v.rx=READ(0x148);
    v.tx=READ(0x14c);
    v.live=READ(0x154);
    if (READ(0x140)!=h) return stop(t,LOCK_STALE);
    if (raw) *raw=v;
    if (v.live&32) return stop(t,LOCK_UNSAFE);
    if (v.result>>16) return stop(t,LOCK_ABORTED);
    if ((v.live&7)!=((h>>7)&7)) return stop(t,LOCK_STALE);
    if (v.result!=WINDOW || !consistent(v.rx,(h>>12)&1,(h>>10)&1) ||
        !consistent(v.tx,(h>>13)&1,(h>>11)&1)) return stop(t,LOCK_INVALID);
    *out=v;
    t->polls=0;
    if ((h&0xc00)!=0xc00 || (v.live&24)!=24) return stop(t,LOCK_LOST);
    if ((v.rx>>16)>=GUARD || (v.tx>>16)>=GUARD) return stop(t,LOCK_LATE);
    return LOCK_CAPTURED;
}

enum obc_lock_result obc_lock_poll(struct obc_lock_ticket *t,struct obc_lock_record *out,int cancel)
{
    return obc_lock_poll_raw(t,out,cancel,0);
}
