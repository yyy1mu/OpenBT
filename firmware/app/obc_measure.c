#include "obc_measure.h"
#include "obc_platform.h"
#include "obc_dac.h"
#include "obc_clock.h"
#include <errno.h>
#include "obc_temp.h"
#define LIVE 0x43c20154u

static int park(struct obc_series *s)
{
    if (!obc_lock_park()) return s->park_error=-EIO;
    uint64_t start=obc_timer_ticks();
    uint64_t last_low=start;
    for (unsigned i=0;i<65536;i++) {
        uint32_t v=obc_read32(LIVE);
        if ((v&~24u)!=7) return s->park_error=-EIO;
        uint64_t now=obc_timer_ticks();
        if (now-start>=OBC_TICKS_PER_SECOND/500u) break;
        if (v!=31) last_low=now;
        if (now-start>=(OBC_TICKS_PER_SECOND+1599u)/1600u &&
            now-last_low>=(OBC_TICKS_PER_SECOND+39999u)/40000u) return 0;
    }
    return s->park_error=-ETIMEDOUT;
}

static int wait_phase(struct obc_series *s,uint64_t start,unsigned index)
{
    uint64_t due=(uint64_t)OBC_TICKS_PER_SECOND*32u*index/25u;
    for (unsigned i=0;i<1000000;i++) {
        if (s->cancel && s->cancel()) return -ECANCELED;
        int rc=obc_temp_check();
        if (rc) return rc;
        if (obc_clock_check() || obc_dac_idle() || !obc_window_idle() || obc_read32(LIVE)!=31) return -EIO;
        uint64_t elapsed=obc_timer_ticks()-start;
        if (elapsed>=due) return elapsed-due<OBC_TICKS_PER_SECOND/100u?0:-ETIMEDOUT;
    }
    return -ETIMEDOUT;
}

int obc_measure(void *context)
{
    struct obc_series *s=context;
    if (!s) return -EINVAL;
    *s=(struct obc_series){.cancel=s->cancel};
    int rc=0;
    for (unsigned i=0;i<OBC_WALK_COUNT;i++) {
        if (i && i%6==0 && park(s)) return s->park_error;
        if (s->cancel && s->cancel()) {rc=-ECANCELED;break;}
        rc=obc_temp_check();
        if (rc) break;
        struct obc_trial *t=&s->trials[i];
        t->origin=obc_walk_from(i);
        t->target=obc_walk_to(i);
        t->before=obc_read32(LIVE);
        if (t->before!=(24u|t->origin) || obc_clock_check() || obc_dac_idle()) {rc=-EIO;break;}
        struct obc_lock_ticket ticket;
        struct obc_lock_record valid;
        s->count++;
        t->status=obc_lock_begin(&ticket,t->target);
        while (t->status==LOCK_PENDING)
            t->status=obc_lock_poll_raw(&ticket,&valid,s->cancel && s->cancel(),&t->raw);
        t->after=obc_read32(LIVE);
        if (t->status==LOCK_CAPTURED || t->status==LOCK_LATE || t->status==LOCK_LOST) {
            if (((valid.header>>4)&7)!=t->origin || (valid.header>>14&3)!=3 ||
                (t->after&32) || obc_clock_check() || obc_dac_idle()) {rc=-EIO;break;}
            if (t->status==LOCK_CAPTURED && t->after==(24u|t->target)) continue;
            rc=-EIO;
        } else rc=t->status==LOCK_CANCELLED?-ECANCELED:-EIO;
        break;
    }
    if (park(s)) return s->park_error;
    if (rc || s->count!=OBC_WALK_COUNT) return rc?rc:-EIO;
    uint64_t start=obc_timer_ticks();
    for (unsigned i=0;i<OBC_WINDOWS;i++) {
        if (i && (rc=wait_phase(s,start,i))) return rc;
        rc=obc_window_diag(&s->window,s->cancel);
        s->records[i]=s->window;
        s->attempted++;
        if (s->window.status==1 && obc_window_idle()) return rc;
        if (!s->window.stopped) return s->park_error=-EIO;
        if (park(s)) return s->park_error;
        if (rc) return rc;
        if (obc_temp_check() || obc_clock_check() || obc_dac_idle() || !obc_window_idle() || obc_read32(LIVE)!=31) return -EIO;
        if (i) {
            uint32_t prev=s->records[i-1].task;
            if (s->window.task!=(prev==UINT32_MAX?1:prev+1)) return -EIO;
        }
        s->mask|=1u<<s->window.slot;
    }
    return (s->mask&(s->mask-1u))?0:-EAGAIN;
}
