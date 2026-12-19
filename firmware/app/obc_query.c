#include "br_ram_seed.h"
#include "mbedtls/platform_util.h"
#include "obc_probe.h"
#include "obc_air_cmd.h"
#include <string.h>
#include "obc_query.h"
#include "obc_platform.h"
#include <errno.h>

void obc_query_start(struct obc_query *q, uint32_t session)
{
    volatile uint8_t *p=(volatile uint8_t *)q;
    for (size_t i=0;i<sizeof *q;++i) p[i]=0;
    if (session) obc_reset(&q->rx,session,1);
}

static uint32_t le32(const uint8_t *b)
{
    return b[0]|(uint32_t)b[1]<<8|(uint32_t)b[2]<<16|(uint32_t)b[3]<<24;
}

static int read_seed(void *ctx,uint8_t *out,size_t n)
{
    if(n!=48)return -1;
    memcpy(out,ctx,n);
    return 48;
}

static void forget(struct obc_query *q)
{
    q->saved=0;
    mbedtls_platform_zeroize(q->previous,sizeof q->previous);
    mbedtls_platform_zeroize(q->rx.raw,sizeof q->rx.raw);
}

int obc_query_step(struct obc_query *q, uint8_t v)
{
    if (!q->rx.session) return 0;
    unsigned used=q->rx.used;
    uint32_t seq=q->rx.expected;
    int n=obc_feed(&q->rx,v,1);
    if(n<0 && used>27){
        forget(q);
        return n;
    }
    if (n==-EACCES && q->saved && used==q->saved) {
        for (unsigned i=0;i<used;++i)
            if (q->previous[i]!=q->rx.raw[i]) return n;
        return q->size;
    }
    if (n<=0) return n;
    const uint8_t *h=obc_payload(&q->rx);
    if (h[0]!=1) {
        mbedtls_platform_zeroize(q->rx.raw,sizeof q->rx.raw);
        q->rx.expected=seq;
        return -EINVAL;
    }
    uint32_t launch=q->launch?q->launch:212;
    int sensitive=(h[1]==0x1a && h[2]==0xfc) || h[3]>8 || (h[1]==0x16 && h[2]==0xfc && h[3]!=8);
    uint8_t e[14+OBC_AIR_RESULT_SIZE]={4,14,4,1,h[1],h[2],1,0x42,0xde,0xc0,0,0x82,2};
    if (h[1]==9 && h[2]==16) {
        if (h[3]) e[6]=18;
        else { e[2]=10; e[6]=0; }
    } else if (h[1]==0x14 && h[2]==0xfc) {
        if (h[3]!=8) e[6]=18;
        else {
            e[6]=obc_probe_report(h[11],e+15);
            if (!e[6]) {
                e[2]=20;
                for (unsigned i=0;i<8;i++) e[7+i]=h[4+i];
            }
        }
    }
    else if(h[1]==0x1a && h[2]==0xfc){
        const uint8_t *prev=q->previous+11;
        struct br_ram_seed seed={0};
        e[6]=18;
        if(h[3]==62 && memcmp(h+60,(uint8_t[6]){0},6) &&
           memcmp(h+60,(uint8_t[]){255,255,255,255,255,255},6) &&
           memcmp(h+60,(uint8_t[]){66,222,192,0,130,2},6) && (h[11]==5 || (h[11]==4 && seq==212)) && q->bond &&
           q->rx.session==USB28_SESSION && (seq==212 || (seq==q->next && seq>212)) &&
           q->saved==27 && !memcmp(prev,"\x01\x14\xfc\x08",4) && prev[11]==209 && !memcmp(prev+4,h+4,7)){
            uint32_t stream=le32(h+4),mode=h[11];
            if(stream && stream!=USB28_SESSION && stream!=q->stream && !br_ram_open(&seed,read_seed,(void *)(h+12))){
                q->launch=seq;q->stream=stream;q->task=0;q->next=0;
                q->air=NULL;q->secure=NULL;
                e[2]=sizeof e-3;
                memcpy(e+7,h+4,7);
                uint8_t address[6];
                memcpy(address,h+60,sizeof address);
                forget(q);
                e[6]=q->bond(e+14,stream,&seed,mode,seq,address);
                if(!e[6] && e[14]==1 && !e[19] && (e[20]&3)==3 && e[22]==127 && le32(e+33)==0x01670167u)
                    q->task=le32(e+15);
                if(!q->task)q->bond=NULL;
            }
        }
        br_ram_close(&seed);
    }
    else if (h[1]==0x16 && h[2]==0xfc) {
        const uint8_t *prev=q->previous+11;
        e[6]=12;
        if (sensitive) {
            struct br_ram_seed seed={0};
            e[6]=18;
            if(h[3]==56 && h[11]==3 && q->secure && q->rx.session==USB28_SESSION && seq==212 &&
               q->saved==27 && !memcmp(prev,"\x01\x14\xfc\x08",4) && prev[11]==209 && !memcmp(prev+4,h+4,7)){
                uint32_t stream=le32(h+4);
                e[2]=20;
                memcpy(e+7,h+4,7);
                if(stream && stream!=USB28_SESSION && !br_ram_open(&seed,read_seed,(void *)(h+12))){
                    uint8_t (*run)(uint8_t *,uint32_t,struct br_ram_seed *)=q->secure;
                    q->air=NULL;
                    q->secure=NULL;
                    forget(q);
                    e[2]=sizeof e-3;
                    e[6]=run(e+14,stream,&seed);
                }
            }
            br_ram_close(&seed);

        } else if (h[11]!=3) e[6]=18;
        else if (q->air && q->rx.session==USB28_SESSION && seq==212 && q->saved==27 &&
                 !memcmp(prev,"\x01\x14\xfc\x08",4) && prev[11]==209 && !memcmp(prev+4,h+4,7)) {
            e[2]=20;
            memcpy(e+7,h+4,7);
            e[2]=sizeof e-3;
            e[6]=q->air(e+14,le32(h+4));
            q->air=NULL;
        }
    } else if (h[1]==0x18 && h[2]==0xfc) {
        _Static_assert(15+OBC_ACK_REPORT_SIZE<=sizeof e,"watch event size");
        if(h[3]!=8) e[6]=18;
        else if(q->rx.session!=USB28_SESSION || seq!=launch+1 || q->saved || q->air || q->secure || !q->watch) e[6]=12;
        else {
            e[6]=q->watch(le32(h+4),le32(h+8),e+15);
            if(!e[6]){
                memcpy(e+7,h+4,8);
                e[2]=12+OBC_ACK_REPORT_SIZE;
            }
        }
    } else if (h[1]==0x19 && h[2]==0xfc) {
        _Static_assert(15+OBC_START_REPORT_SIZE<=sizeof e,"start event size");
        const uint8_t *prev=q->previous+11;
        if(h[3]!=8) e[6]=18;
        else if(q->rx.session!=USB28_SESSION || seq!=launch+2 || q->saved!=27 || q->air || q->secure ||
                !q->start_report || memcmp(prev,"\x01\x18\xfc\x08",4) || memcmp(prev+4,h+4,8)) e[6]=12;
        else {
            e[6]=q->start_report(le32(h+4),le32(h+8),e+15);
            if(!e[6]){
                memcpy(e+7,h+4,8);
                e[2]=12+OBC_START_REPORT_SIZE;
                if(q->task && q->stream==le32(h+4) && q->task==le32(h+8) && launch<=UINT32_MAX-6)
                    q->next=launch+4;
            }
        }
    }
    if(sensitive){
        forget(q);
        used=0;
    }
    int size=obc_encode(q->reply,sizeof q->reply,q->rx.session,seq,e,3u+e[2],0);
    if (size<0) {
        obc_query_start(q,0);
        return size;
    }
    ++q->executed;
    for (unsigned i=0;i<used;++i) q->previous[i]=q->rx.raw[i];
    q->saved=used;
    q->size=size;
    return size;
}
