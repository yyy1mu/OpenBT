#include "obc_session_test.h"
#include "obc_platform.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned scenario,starts,checks;
static unsigned halt,mode,reads,requested,launched;
int obc_clock_check(void){return 0;}
unsigned launches(void){return launched;}
uint64_t obc_timer_ticks(void){return reads*10u;}
uint32_t obc_read32(uintptr_t a){
 assert(starts==1 && ++reads<500000);
 switch(a-0x43c20000u){
 case 0x150:return (62500u<<16)|2002u;
 case 0x140:return 0;
 case 0x154:return scenario==16 || (scenario==18 && checks>1)?39:31;
 case 0x170:return 0;
 case 0x10:return !requested?0:mode==9?0xc690216cu:0xc6e2016cu;
 case 0x2c:return mode==7?13:32;
 default:assert(0);
 }
}
void obc_write32(uintptr_t a,uint32_t v){if(a==0x43c20010u){assert(!requested && v==0x42535431u);requested=1;return;}assert(a==0x43c2002cu && v==1 && !halt);halt=1;}
#include "obc_query.h"
int obc_safe_check(void){return scenario==15 || (scenario==19 && halt);}
int obc_temp_check(void){++checks;return scenario==14 || (scenario==20 && halt);}
#include "obc_query.h"
#include "obc_start.h"
#include "obc_measure.h"
#include "obc_probe.h"
#include <errno.h>
static struct obc_query q;
static unsigned rfmode;
int obc_measure(void *v){
 struct obc_series *s=v;s->count=(rfmode==1 || rfmode==2)?1:OBC_WALK_COUNT;
 for(unsigned i=0;i<s->count;i++){
    struct obc_trial *t=&s->trials[i];
    t->origin=obc_walk_from(i);t->target=obc_walk_to(i);
    t->before=24|t->origin;t->after=24|t->target;t->status=LOCK_CAPTURED;
    t->raw.header=((i+1)<<16)|0xfc02|(t->origin<<4)|(t->target<<7);
    t->raw.live=t->after;t->raw.result=62500;t->raw.rx=(1000u<<16)|1;
 }
 struct obc_trial *t=&s->trials[0];
 if(rfmode==1){s->trials[1].origin=0;s->trials[1].target=1;s->trials[1].before=8;}
 if(rfmode==1){t->raw.rx=(2100u<<16)|2004;t->status=LOCK_LATE;t->after=31;return -EIO;}
 if(rfmode==2){t->raw.tx=(62500u<<16)|3;t->raw.header&=~0x2800;t->raw.live=8|t->target;t->status=LOCK_LOST;t->after=31;return -EIO;}
 if(rfmode==4)t->raw.result=0;
 for(unsigned i=0;i<(rfmode==11?2u:OBC_WINDOWS);i++){
    unsigned slot=rfmode==12?3:i;
    s->window=(struct obc_window_diag){.task=i+1,.observation=0x80001e67u|(slot<<21)|((6+13*slot)<<13),.samples=39+i,.slot=slot,.locks=14,.stopped=1};
    s->records[s->attempted++]=s->window;
    s->mask|=1u<<slot;
 }
 if(rfmode==11)return -ECANCELED;
 if(rfmode==12)return -EAGAIN;
 return 0;
}
int obc_run_diag(struct obc_start *r,int (*m)(void *),void *v){
 assert(++starts==1);*r=(struct obc_start){.checks={{0xe0000000u,2},{0xe0000001u,14},{0xe0000001u,2}}};if(rfmode==9){r->reset_error=-5;return -5;}
 if(rfmode==3){r->stage=THERMAL;return r->error=-ERANGE;}
 r->live=31;r->load.phase=READY;r->rx.valid=1;r->rx.pass[0]=0x7e7d;r->rx.tap=12;r->rx_delay=12;r->tx_delay=112;
 r->error=m(v);obc_bist_before_shutdown=obc_read32(0x43c20010u);r->stage=r->error?MEASURE:SHUTDOWN;return r->error;
}
#include "obc_air_result.h"
static void mock_stop(uint8_t *out){
    struct obc_air_link last={.task=5,.id1_diag=0x013f80ac,.id1_valid=1,.tx_sense=1};
    struct obc_window_diag d={.task=5,.stopped=1,.start_tx={{40,359},3},.stop_tx={{359,359},3}};
    obc_air_result(out,&d,&last);
}
static uint8_t plain(uint8_t *out,uint32_t stream){assert(stream && !launched);mock_stop(out);launched=1;return 0;}
static uint8_t secure(uint8_t *out,uint32_t stream,struct br_ram_seed *seed){assert(stream && seed && !launched);mock_stop(out);launched=2;return 0;}
void start(unsigned i){rfmode=i==10?2:i;mode=i==5 || i==10?9:i==6?7:0;scenario=i==7?16:i==8?18:0;obc_query_start(&q,USB28_SESSION);obc_probe_start();if(obc_probe_air_ready()){q.air=plain;q.secure=secure;}}
int feed_byte(unsigned v){return obc_query_step(&q,v);}
void *output(void){return q.reply;}
