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
static int cancel(void){return 0;}
uint64_t obc_timer_ticks(void){return 1;}
int obc_air_snapshot(uint32_t t,int (*cb)(void),struct obc_air_link *p){(void)t;(void)cb;(void)p;abort();}
uint32_t obc_read32(uintptr_t a){(void)a;abort();}
void obc_write32(uintptr_t a,uint32_t v){(void)a;(void)v;abort();}
int obc_start_accept(struct obc_config_ticket *k,uint32_t e,uint32_t id,unsigned lt,unsigned tx,unsigned rx,const uint8_t key[16],const uint8_t iv[8],uint32_t ticks,int (*cb)(void)){
 (void)k;(void)e;(void)id;(void)lt;(void)tx;(void)rx;(void)key;(void)iv;(void)ticks;(void)cb;abort();}
#include "br_dm1_delivery.h"
#include "br_ram_seed.h"
#include "obc_air_cmd.h"
#include <stdio.h>
#include <string.h>
static struct br_sc_session central;
static unsigned messages,fail;
static int draw(void *ctx,uint8_t *out,size_t n){(void)ctx;for(unsigned i=0;i<n;i++)out[i]=i+19;return n;}
int obc_air_receive(struct obc_air_acl *q,struct obc_air_packet *p){
    if(fail==4 && !q->rx_last){
        *p=(struct obc_air_packet){.size=5,.data={38,6,0,1,0}};
        q->rx_last++;return 1;
    }
    struct br_offer pkt={0};
    int rc=br_sc_peek(&central,&pkt,1);assert(rc>=0);
    if(!rc)return 0;
    assert(pkt.len==17 || pkt.len==5);
    *p=(struct obc_air_packet){.size=pkt.len+1,.data={(pkt.len<<3)|7}};
    memcpy(p->data+1,pkt.data,pkt.len);q->rx_last++;messages++;
    if(fail==3 && messages==1)p->data[1]=254;
    assert(!br_sc_delivered(&central,pkt.token,1));return 1;
}
int obc_air_submit(struct obc_air_acl *q,const struct obc_air_packet *p){
    assert(!p->dh1 && !q->tx_pending && (p->size==18 || p->size==6));
    assert(!br_sc_receive(&central,2,p->data+1,p->size-1,1));q->tx_pending=++messages;return 1;
}
int obc_air_ack(struct obc_air_acl *q){if(!q->tx_pending)return 0;q->tx_pending=0;return 1;}
static void check(unsigned scenario){
    const uint8_t masks[3][8]={{4,0,0,0,0,4,24,128},{9},{0,3}};
    const uint8_t local[6]={2,130,0,192,222,66},peer[6]={2,0,0,0,0,17};
    struct br_delivery d={0};struct br_route r={3,8,2};struct br_ram_seed seed={0};
    fail=scenario;messages=0;central=(struct br_sc_session){0};
    assert(!br_ram_open(&seed,draw,NULL));assert(!br_delivery_open(&d,r,BR_LINK_PERIPHERAL,local,peer,1,100));
    d.pages.seen=7;
    for(unsigned i=0;i<2;i++){
        d.pages.side[i]=(struct br_page_set){.maximum=2,.have_maximum=1,.observed=7};
        memcpy(d.pages.side[i].mask,masks,24);
    }
    if(fail==2)d.pages.side[1].mask[1][0]=0;
    struct obc_air_lmp s={.accepted=1,.local=1,.peer=1,.queue={.task=3,.epoch=8},.cancel=cancel,.lt=1,
        .pair=&d,.seed=&seed,.masks=masks,.binding=OBC_RECONNECT,.key_valid=fail!=1,.link_key={42}};
    uint8_t key[16]={42},iv[8],aes[16];
    assert(!br_sc_begin(&central,2,BR_LINK_CENTRAL,1,key,peer,local,1,100,draw,NULL));
    for(unsigned i=0;i<12 && s.pair && !s.failed;i++)obc_lmp_step(&s);
    if(fail==4)assert(messages==4 && s.lmp_acked==2 && s.trace.error==-ESTALE && !s.data_acked && !s.sc.task);
    if(fail){assert(s.failed && !s.sc.phase && !s.key_valid && !s.encrypted && !s.pair);return;}
    assert(!s.pair && s.sc.phase && !s.encrypted && !s.prompt_attempt && messages==4 && s.lmp_acked==2);
    assert(!br_sc_take(&central,2,iv,1) && !br_sc_h3(key,BR_LINK_CENTRAL,peer,local,iv,aes));
    assert(!memcmp(aes,s.sc.key,16) && !memcmp(iv,s.sc.iv,8) && !s.key_valid && !seed.remaining);
}
int main(void){for(unsigned i=0;i<5;i++)check(i);puts("PASS DM1 SC to encryption start, missing key, missing SC, no SSP fallback, partial signal blocks handoff");}
