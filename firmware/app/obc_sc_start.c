#include "obc_sc_start.h"
#include "obc_platform.h"
#include <string.h>
#include <errno.h>

enum { AUTH,MODE,MODE_ACK,SIZE_REQ,SIZE_ACK,START,QUEUED };

void obc_sc_clear(struct obc_sc_start *s)
{
    if(!s)return;
    volatile unsigned char *p=(volatile unsigned char *)s;
    for(size_t i=0;i<sizeof *s;i++)p[i]=0;
}

static int reject(struct obc_sc_start *s)
{
    obc_sc_clear(s);
    return -EPROTO;
}

static int valid(const struct obc_sc_start *s,uint32_t task,uint32_t epoch)
{
    return s && task && epoch && task==s->task && epoch==s->epoch && s->attempt &&
           s->lt && s->lt<=7 && obc_timer_ticks()<s->deadline;
}

void obc_sc_authenticated(void *ctx,uint32_t attempt,const uint8_t link[16],
                          const uint8_t aes[16],const uint8_t aco[8])
{
    struct obc_sc_start *s=ctx;
    if(!s || !link || !aes || !aco || s->phase!=AUTH || s->attempt!=attempt ||
       !valid(s,s->task,s->epoch)){
        obc_sc_clear(s);
        return;
    }
    memcpy(s->key,aes,16);
    memcpy(s->iv,aco,8);
    s->phase=MODE;
}

int obc_sc_acked(struct obc_sc_start *s,uint32_t task,uint32_t epoch,unsigned op)
{
    if(!valid(s,task,epoch))return reject(s);
    if(s->phase==MODE_ACK && op==15)s->phase=SIZE_REQ;
    else if(s->phase==SIZE_ACK && op==16)s->phase=START;
    else return reject(s);
    return 0;
}

int obc_sc_request(struct obc_sc_start *s,uint32_t task,uint32_t epoch,const uint8_t *p,size_t n,
                   unsigned tx_next,unsigned rx_next,uint32_t id,int (*cancel)(void))
{
    if(!valid(s,task,epoch) || !p || (cancel && cancel()))return reject(s);
    if(s->phase==MODE && n==2 && p[0]==30 && p[1]==1){s->phase=MODE_ACK;return 15;}
    if(s->phase==SIZE_REQ && n==2 && p[0]==32 && p[1]==16){s->phase=SIZE_ACK;return 16;}
    if(s->phase!=START || n!=17 || p[0]!=34)return reject(s);
    uint64_t now=obc_timer_ticks();
    if(now>=s->deadline)return reject(s);
    uint64_t left=s->deadline-now;
    struct obc_config_ticket ticket={0};
    int rc=obc_start_accept(&ticket,epoch,id,s->lt,tx_next,rx_next,s->key,s->iv,
                            left>UINT32_MAX?UINT32_MAX:(uint32_t)left,cancel);
    if(rc)obc_sc_clear(s);
    else {
        struct obc_sc_start next={.task=task,.epoch=epoch,.lt=s->lt,.attempt=s->attempt,
                                  .deadline=s->deadline,.phase=QUEUED,.ticket=ticket};
        memcpy(next.iv,s->iv,sizeof next.iv);
        obc_sc_clear(s);
        *s=next;
        obc_sc_clear(&next);
    }
    return rc;
}
