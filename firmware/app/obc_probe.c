#include "obc_probe.h"
#include "obc_start.h"
#include "obc_measure.h"
#include <string.h>
#include <errno.h>
enum { EXTRA_TRIALS=33+2*OBC_WINDOWS, PAGE_COUNT=EXTRA_TRIALS+5*(OBC_WALK_COUNT-3) };
_Static_assert(PAGE_COUNT==206, "probe page count");
static uint8_t pages[PAGE_COUNT+4][8];
static unsigned started,ready;
static int air_ready;
int obc_probe_air_ready(void){return air_ready;}
#include "obc_safe.h"
#include "obc_temp.h"
#include "obc_platform.h"
#include "obc_session_test.h"
#define PROBE 0x43c2002cu
enum { UNSAFE=1, THERMAL_FAULT=2, WRONG_ID=4, NOT_PARKED=8, TX_ACTIVE=16, CLEANUP_FAILED=32 };
static uint8_t guard(uint8_t *live)
{
    uint8_t flags=obc_temp_check()?THERMAL_FAULT:0;
    if (obc_safe_check()) flags|=UNSAFE;
    if (obc_read32(0x43c20150u)!=((62500u<<16)|2002u)) flags|=WRONG_ID;
    *live=(uint8_t)obc_read32(0x43c20154u);
    if ((obc_read32(0x43c20140u)&1u) || (*live&7u)!=7u) flags|=NOT_PARKED;
    if (*live&32u) flags|=TX_ACTIVE;
    return flags;
}
static void session_report(const struct obc_start *r,const struct obc_series *s,int cancelled)
{
    uint8_t *g=pages[25];
    g[1]=guard(&g[4]);
    if (r->stage==THERMAL) g[1]|=THERMAL_FAULT;
    if (r->reset_error || r->leave_error || r->park_error || r->load.cleanup || s->park_error) g[1]|=CLEANUP_FAILED;
    if (g[1] || r->error==-ECANCELED || cancelled) {
        pages[24][4]=127;
        obc_write32(PROBE,1);
    } else {
        g[0]=1;
        obc_session_test(pages[24]);
        if (pages[24][4]) obc_write32(PROBE,1);
    }
    for (unsigned i=0;i<16384;i++) {
        uint32_t state=obc_read32(PROBE);
        if (state==32u && !obc_read32(0x43c20170u)) {g[3]=1;break;}
    }
    g[2]=guard(&g[5]) | (g[1]&THERMAL_FAULT);
}
static void pair(unsigned page,uint32_t lo,uint32_t hi)
{
    for (unsigned i=0;i<4;i++) {
        pages[page][i]=(uint8_t)(lo>>(8*i));
        pages[page][4+i]=(uint8_t)(hi>>(8*i));
    }
}
static void window_pages(unsigned summary,unsigned detail,const struct obc_window_diag *w)
{
    pair(summary,w->task,(uint32_t)w->status|((uint32_t)w->slot<<8)|
        ((uint32_t)w->locks<<16)|((uint32_t)w->stopped<<24));
    pair(detail,w->observation,w->samples);
}
static int measure_startup(void *context)
{
    int rc=obc_measure(context);
    if (rc) return rc;
    struct obc_series *s=context;
    if (s->cancel && s->cancel()) return -ECANCELED;
    return obc_bist_start();
}

void obc_probe_start(void)
{
    obc_probe_start_cancel(0);
}
void obc_probe_start_cancel(int (*cancel)(void))
{
    if (started) return;
    started=1;
    struct obc_start r={0};
    static struct obc_series s;
    s.cancel=cancel;
    int rc=obc_run_diag(&r,measure_startup,&s);
    memcpy(pages[0],"USB28",5);
    pages[0][5]=PAGE_COUNT;
    window_pages(27,31,&s.window);
    pair(32,s.attempted,s.mask);
    for (unsigned i=0;i<OBC_WINDOWS;i++) window_pages(33+2*i,34+2*i,&s.records[i]);
    for (unsigned i=0;i<3;i++) pair(28+i,r.checks[i][0],r.checks[i][1]);
    pair(26,r.rx_delay,r.tx_delay);
    pages[0][6]=s.count;
    pages[0][7]=1;
    pair(1,r.stage,r.error);
    pair(2,r.leave_error,r.reset_error);
    pair(3,r.park_error,s.park_error);
    pair(4,r.load.cleanup,rc);
    pair(5,r.rx.pass[0]|((uint32_t)r.rx.pass[1]<<16),r.rx.valid|((uint32_t)r.rx.clock_path<<8)|((uint32_t)r.rx.tap<<16));
    pair(6,r.live,r.load.phase|(r.load.dir<<8)|(r.load.slot<<16));
    memcpy(pages[7],r.load.matches.mask[0],8);
    memcpy(pages[8],r.load.matches.mask[1],8);
    for (unsigned i=0;i<s.count && i<OBC_WALK_COUNT;i++) {
        const struct obc_trial *t=&s.trials[i];
        unsigned p=i<3 ? 9+5*i : EXTRA_TRIALS+5*(i-3);
        pair(p,t->origin,t->target);
        pair(p+1,t->before,t->after);
        pair(p+2,t->status,t->raw.header);
        pair(p+3,t->raw.result,t->raw.rx);
        pair(p+4,t->raw.tx,t->raw.live);
    }
    int cancelled=cancel && (cancel() || cancel());
    if (cancelled && !rc) pair(4,r.load.cleanup,-ECANCELED);
    session_report(&r,&s,cancelled);
    memcpy(pages[206],"USB28G\x01\x00",8);
    pair(207,obc_bist_diag[0],obc_bist_diag[1]);
    pair(208,obc_bist_diag[2],obc_bist_diag[3]);
    pair(209,obc_bist_before_shutdown,OBC_TICKS_PER_SECOND);
    ready=1;
    air_ready=!rc && !cancelled && r.stage==SHUTDOWN && !pages[24][4] && pages[25][0]==1 &&
              !pages[25][1] && !pages[25][2] && pages[25][3]==1;
}
uint8_t obc_probe_report(unsigned page,uint8_t out[8])
{
    if (!ready) return 12;
    if (page>=PAGE_COUNT+4) return 18;
    memcpy(out,pages[page],8);
    return 0;
}
