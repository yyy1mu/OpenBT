#include "obc_air_lmp.h"
#include "obc_air_link.h"
#include "obc_platform.h"
#include <assert.h>
#include <stdlib.h>
#include <errno.h>
int obc_air_session_live(const struct obc_config_ticket *k){return k->epoch==8;}
int obc_air_session_check(const struct obc_config_ticket *k,struct obc_session_diag *d){assert(d);return obc_air_session_live(k);}
int obc_air_abort(int rc){abort();return rc;}
void obc_event_reset(struct obc_event_reader *r){*r=(struct obc_event_reader){0};}
enum obc_event_result obc_event_poll(struct obc_event_reader *r,uint32_t epoch,struct obc_event *e){assert(r && epoch==8 && e);return OBC_EVENT_WAIT;}
static unsigned f,ack,op,submitted,queued,reads;
static int cancel(void){return f==9;}
uint64_t obc_timer_ticks(void){return 1;}
int obc_air_ack(struct obc_air_acl *q){(void)q;int r=ack;ack=0;return r;}
int obc_air_submit(struct obc_air_acl *q,const struct obc_air_packet *p){(void)q;assert(p->size==3 && p->data[1]==6 && p->data[2]==15+submitted);submitted++;return 1;}
int obc_air_receive(struct obc_air_acl *q,struct obc_air_packet *p){(void)q;reads++;if(!op)return 0;
 *p=(struct obc_air_packet){.size=op==17?18:3,.seqn=1,.data={op==17?143:23,op<<1,op==15?1:16}};op=0;return 1;}
int obc_air_snapshot(uint32_t task,int (*cb)(void),struct obc_air_link *p){assert(task==3 && cb==cancel);*p=(struct obc_air_link){.flags=3,.task=3,.epoch=f==5?4:8,.lt=f==6?2:1,.reply=127};return 0;}
uint32_t obc_read32(uintptr_t a){if(a==0x43c50120)return f==7?0:0x53510101;assert(a==0x43c50124);return f==2?0:f==3?24:f==4?18:f==8?20:16+(f&1);}
int obc_start_accept(struct obc_config_ticket *k,uint32_t e,uint32_t id,unsigned lt,unsigned tx,unsigned rx,const uint8_t key[16],const uint8_t iv[8],uint32_t ticks,int (*cb)(void)){
 assert(e==8 && id && lt==1 && tx==(f&1) && rx==0 && key[0]==1 && iv[0]==1 && ticks && cb==cancel);queued++;k->epoch=e;return 0;}
int main(int argc,char **argv){assert(argc==2);f=atoi(argv[1]);struct obc_air_lmp s={.accepted=1,.local=1,.peer=1,.queue={.task=3,.epoch=8},.cancel=cancel,.sc={.task=3,.epoch=8,.attempt=2,.deadline=100,.lt=1}};
 uint8_t a[16]={1};obc_sc_authenticated(&s.sc,2,a,a,a);
 op=15;if(f==9){assert(obc_lmp_step(&s)<0 && !submitted);return 0;}
 assert(!obc_lmp_step(&s) && submitted==1);op=16;assert(!obc_lmp_step(&s) && reads==1);
 ack=1;assert(!obc_lmp_step(&s) && submitted==2);op=17;assert(!obc_lmp_step(&s) && reads==2);
 ack=1;int rc=obc_lmp_step(&s);assert((rc==0)==(f<2) && queued==(f<2) && !s.sc.key[0]);
 if(f<2){assert(s.sc.iv[0]==1);s.tx.size=3;assert(!obc_lmp_step(&s) && submitted==2 && reads==3 && s.sc.ticket.epoch==8);}
}

void obc_write32(uintptr_t a,uint32_t v){(void)a;(void)v;abort();}
