#include "br_post.h"
#include "obc_query.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
extern int br_post_reconnect(struct br_post *,struct br_route,const uint8_t [16],uint64_t,br_random_read,void *) __attribute__((weak));
static int draw(void *ctx,uint8_t *out,size_t n){memset(out,*(unsigned *)ctx,n);return (int)n;}
static void consume(void *arg,uint32_t epoch,const uint8_t *link,const uint8_t *aes,const uint8_t *aco){
    assert(epoch && link && aco);memcpy(arg,aes,16);
}
static void exchange(unsigned round,int bad,uint8_t *key){
    struct br_post p={0};struct br_sc_session c={0};struct br_route r={2,4,round};
    uint8_t local[6]={2},peer[6]={4},lk[16]={7},aco[8],aes[16];unsigned a=3,b=round+10;
    assert(!br_post_open(&p,r,BR_LINK_PERIPHERAL,local,peer,1,99));
    assert(br_post_reconnect(&p,(struct br_route){1,4,round},lk,2,draw,&a)<0);
    assert(!br_post_reconnect(&p,r,lk,2,draw,&a));
    if(bad)lk[1]^=1;
    assert(!br_sc_begin(&c,round,BR_LINK_CENTRAL,1,lk,peer,local,2,99,draw,&b));
    for(int i=0;i<4;i++){
        struct br_offer pkt={0};
        if(i==0 || i==3){
            assert(br_sc_peek(&c,&pkt,3)==1 && !br_sc_delivered(&c,pkt.token,4));
            assert(!br_post_receive(&p,r,pkt.data,pkt.len,5,draw,&a));
        }else{
            assert(br_post_peek(&p,r,&pkt,6)==1);
            assert(br_post_delivered(&p,r,pkt.token^(1ull<<32),7)<0);
            assert(!br_post_delivered(&p,r,pkt.token,7));
            int rc=br_sc_receive(&c,round,pkt.data,pkt.len,8);
            if(i==2 && bad){assert(rc<0 && !br_post_cancel(&p,r));return;}
            assert(!rc);
        }
    }
    assert(!bad && !br_sc_take(&c,round,aco,10));
    assert(!br_sc_h3(lk,BR_LINK_CENTRAL,peer,local,aco,aes));
    assert(!br_post_finish(&p,r,10,consume,key) && !memcmp(key,aes,16));
    assert(!memcmp(&p,&(struct br_post){0},sizeof p));
}
uint8_t obc_probe_report(unsigned page,uint8_t out[8]){memset(out,0,8);return page==209?0:1;}
static unsigned runs,unsafe;
static uint8_t trial(uint8_t *out,uint32_t stream,struct br_ram_seed *seed,unsigned mode,uint32_t seq,const uint8_t *address){
    assert(!memcmp(address,(uint8_t[]){34,0,0,0,0,2},6));
    assert(seed && stream==7+runs && seq==212+runs*4 && mode==(runs?5:4));
    out[0]=1;out[1]=3+runs++;out[6]=3;out[8]=127;
    out[19]=out[21]=103;out[20]=out[22]=1;
    if(unsafe)out[21]=0;
    return 0;
}
static uint8_t diag(uint32_t stream,uint32_t task,uint8_t *out){(void)out;return stream==6+runs && task==2+runs ? 0:12;}
static int send_cmd(struct obc_query *q,unsigned seq,uint8_t *cmd){
    uint8_t wire[OBC_WIRE_MAX];int n=obc_encode(wire,sizeof wire,USB28_SESSION,seq,cmd,4+cmd[3],1),k=0;
    assert(n>0);for(int i=0;i<n;i++)k=obc_query_step(q,wire[i]);
    if(k<0)return -1;
    assert(k>0);struct obc_decoder rx;obc_reset(&rx,USB28_SESSION,seq);
    for(int i=0;i<k;i++)n=obc_feed(&rx,q->reply[i],0);
    assert(n>=7);return obc_payload(&rx)[6];
}
static void lifecycle(unsigned scenario){
    struct obc_query q;obc_query_start(&q,USB28_SESSION);q.rx.expected=211;
    q.watch=q.start_report=diag;q.bond=trial;runs=0;unsafe=scenario==1;
    uint8_t page[]={1,0x14,0xfc,8,7,0,0,0,1,2,3,209};
    uint8_t cmd[66]={1,0x1a,0xfc,56,7,0,0,0,1,2,3,4};
    for(unsigned i=12;i<60;i++)cmd[i]=i;
    assert(!send_cmd(&q,211,page));
    if(scenario>=5){
        if(scenario!=5)cmd[3]=62;
        if(scenario==7)memset(cmd+60,255,6);
        if(scenario==8)memcpy(cmd+60,(uint8_t[]){66,222,192,0,130,2},6);
        assert(send_cmd(&q,212,cmd)==18 && !runs);
        return;
    }
    cmd[3]=62;memcpy(cmd+60,(uint8_t[]){34,0,0,0,0,2},6);
    assert(!send_cmd(&q,212,cmd) && runs==1);
    assert(!q.saved && !memcmp(q.rx.raw,(uint8_t[OBC_RAW_MAX]){0},OBC_RAW_MAX));
    assert(send_cmd(&q,212,cmd)<0 && runs==1);
    uint8_t d[]={1,0x18,0xfc,8,7,0,0,0,3,0,0,0};
    assert(!send_cmd(&q,213,d));d[1]++;if(scenario==4)d[8]++;
    assert(!!send_cmd(&q,214,d)==(scenario==4));
    if(scenario!=2)page[4]=cmd[4]=8;
    if(scenario!=3)cmd[11]=5;
    cmd[12]++;assert(!send_cmd(&q,215,page));
    assert(!!send_cmd(&q,216,cmd)==!!scenario && runs==(scenario?1:2));
}
int main(void){
    if(!br_post_reconnect){puts("FAIL missing bound SC authentication");return 1;}
    uint8_t a[16],b[16];exchange(1,0,a);exchange(2,0,b);assert(memcmp(a,b,16));exchange(3,1,b);
    struct br_post p={0};struct br_route r={1,2,3};unsigned n=1;
    assert(!br_post_open(&p,r,BR_LINK_PERIPHERAL,(uint8_t[6]){1},(uint8_t[6]){2},1,3));
    assert(br_post_reconnect(&p,r,a,3,draw,&n)<0 && !p.phase);
    for(unsigned i=9;i--;)lifecycle(i);
    puts("PASS rearm, unsafe stop, stale stream, duplicate pair, mismatched diagnostics");
    puts("PASS mutual SC, fresh sessions, wrong key, stale token, expiry, zeroization");
}
