#include "obc_window_diag.h"
#include "obc_window.h"
#include "obc_load.h"
#include "obc_observation.h"
#include "obc_clock.h"
#include "obc_dac.h"
#include "obc_temp.h"
#include "obc_platform.h"
#include "obc_mode_request.h"
#include <errno.h>
#include <stddef.h>
#define RADIO 0x43c50000u
#define READ(x) obc_read32(RADIO+(x))
#define WRITE(x,v) obc_write32(RADIO+(x),v)
#define LIVE 0x43c20154u
#define LOCKED_MUTED_PARKED 0x1fu
#define IDLE 0xe0000001u
#define ACTIVE 0xe0000006u

int obc_window_check(int reset, uint32_t snapshot[2])
{
    if (READ(0x14)!=0x42523031u || READ(0x54)!=0x26121208u) return 0;
    uint32_t state=READ(0x18), window=READ(0x48);
    if (snapshot) {
        snapshot[0]=state;
        snapshot[1]=window;
    }
    if (state!=IDLE && (!reset || state!=(IDLE&~1u) || READ(0x1c)!=0)) return 0;
    return !(window&~14u) && !(obc_read32(LIVE)&32u);
}

int obc_window_idle(void)
{
    return obc_window_check(0,NULL);
}

static int release(void)
{
    WRITE(0,2);
    WRITE(0x48,0);
    uint64_t start=obc_timer_ticks();
    for (unsigned i=0;i<16384 && obc_timer_ticks()-start<OBC_TICKS_PER_SECOND/500u;i++) {
        if (READ(0x18)==IDLE && !(READ(0x48)&1) && (obc_read32(LIVE)&39)==7 && !obc_dac_idle()) return 1;
    }
    return 0;
}

static int air_ready(uint32_t task,uint64_t start)
{
    return !obc_temp_check() && !obc_clock_check() && !obc_dac_idle() &&
           READ(0x18)==ACTIVE && READ(0x1c)==task && obc_read32(0x43c20178u)==0x33u &&
           obc_timer_ticks()-start<OBC_TICKS_PER_SECOND/250u;
}

static int run_window(struct ad9361_rf_phy *phy,struct obc_window_diag *d,int secure,int (*cancel)(void),int (*step)(uint32_t))
{
    if (!d) return -EINVAL;
    *d=(struct obc_window_diag){.status=1,.slot=255};
    if (READ(0x14)!=0x42523031u || READ(0x54)!=0x26121208u || READ(0x18)!=IDLE ||
        READ(0x108)!=0x534c0101u || READ(0x48)!=14 || obc_read32(LIVE)!=LOCKED_MUTED_PARKED || (obc_read32(0x43c20140u)&1) ||
        obc_temp_check() || obc_clock_check() || obc_dac_idle()) return -EIO;
    if (cancel && cancel()) return -ECANCELED;
    if (step && ((READ(0xc4)>>26)&3u)!=2u) return -EINVAL;
    int selected=0, requested=0, mute_failed, idle_failed;
    uint32_t prev=READ(0x1c);
    uint64_t start=obc_timer_ticks();
    if (step) d->air_deadline=start+(secure?10ull:3ull)*OBC_TICKS_PER_SECOND;
    d->status=2;
    WRITE(0x48,1);
    if (READ(0x48)!=15) goto stop;
    WRITE(0x18,1);
    d->status=3;
    for (unsigned i=0;i<8192 && obc_timer_ticks()-start<OBC_TICKS_PER_SECOND/250u;i++) {
        if (cancel && cancel()) {d->status=4;break;}
        if (READ(0x18)!=ACTIVE) continue;
        d->task=READ(0x1c);
        if (d->task!=(prev==UINT32_MAX?1:prev+1)) {d->status=5;break;}
        if (obc_temp_check()) {d->status=6;break;}
        if (!selected) {
            requested=1;
            int rc=obc_mode_request(step?OBC_BR_PLAIN:OBC_RF_DIAG,OBC_TICKS_PER_SECOND/2000u,cancel);
            if (rc) {d->status=rc==-ECANCELED?4:32;break;}
            selected=1;
            if (step) {
                if (cancel()) {d->status=4;break;}
                if (!air_ready(d->task,start)) {d->status=34;break;}
                if (obc_air_tx_begin(phy,&d->start_tx)) {d->status=35;break;}
                if (cancel()) {d->status=4;break;}
                if (!air_ready(d->task,start)) {d->status=34;break;}
            }
            if (obc_dac_select_br()) {d->status=6;break;}
        }
        if (obc_dac_pair_ready()) {d->status=6;break;}
        if (cancel && cancel()) {d->status=4;break;}
        if (step) {
            uint64_t renewed=start;
            d->status=7;
            for (unsigned j=0;j<(secure?14000000u:4000000u);j++) {
                if (cancel()) {d->status=4;break;}
                if (READ(0x18)!=ACTIVE || READ(0x1c)!=d->task) {d->status=5;break;}
                if (obc_temp_check() || obc_clock_check() || obc_dac_pair_ready()) {d->status=6;break;}
                uint64_t now=obc_timer_ticks();
                if (now>=d->air_deadline) break;
                if (now-renewed>=OBC_TICKS_PER_SECOND/10u) {
                    WRITE(0x1c,d->task);
                    renewed=now;
                }
                int result=step(d->task);
                d->samples++;
                if (!result) continue;
                if (result==-ECANCELED) d->status=4;
                else if (result!=1 || READ(0x18)!=ACTIVE || READ(0x1c)!=d->task) d->status=5;
                else if (obc_timer_ticks()<d->air_deadline) d->status=0;
                break;
            }
            break;
        }
        enum obc_window_result r=obc_window_sample(d->task,cancel,&d->slot,&d->observation);
        if (r==WINDOW_CANCELLED) {d->status=4;break;}
        if (r!=WINDOW_OK) {d->status=8+r;break;}
        d->samples++;
        d->locks=(uint8_t)READ(0x48);
        d->status=7;
        if (d->slot==7 || d->locks!=14 || !obc_window_confirmed(d->observation) ||
            ((d->observation>>21)&7u)!=d->slot) continue;
        if (cancel && cancel()) {d->status=4;break;}
        if (obc_dac_pair_ready()) {d->status=6;break;}
        if (READ(0x18)==ACTIVE && READ(0x1c)==d->task && obc_read32(LIVE)==LOCKED_MUTED_PARKED &&
            obc_timer_ticks()-start<OBC_TICKS_PER_SECOND/250u) d->status=0;
        break;
    }
stop:
    mute_failed=selected && obc_dac_mute();
    idle_failed=requested && obc_mode_request(OBC_IDLE,OBC_TICKS_PER_SECOND/2000u,NULL);
    d->stopped=release() && !mute_failed && !idle_failed;
    if (idle_failed) d->status=33;
    if (mute_failed) d->status=6;
    if (step && obc_air_tx_end(phy,&d->stop_tx)) {d->stopped=0;d->status=36;}
    if (!d->stopped) return -EIO;
    if (d->status==4) return -ECANCELED;
    if (step && d->status==7) return -ETIMEDOUT;
    return d->status?-EIO:0;
}

int obc_window_diag(struct obc_window_diag *d,int (*cancel)(void))
{
    return run_window(NULL,d,0,cancel,NULL);
}

int obc_air_scan(struct ad9361_rf_phy *phy,struct obc_window_diag *d,int secure,int (*cancel)(void),int (*step)(uint32_t))
{
    if (!phy || (secure!=0 && secure!=1) || !cancel || !step) return -EINVAL;
    return run_window(phy,d,secure,cancel,step);
}
