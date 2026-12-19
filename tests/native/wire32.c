#include "obc_service.c"
#include "obc_air_link.h"
#include "mbedtls/platform_util.h"
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

static unsigned mode,online;
static uint8_t byte,out[OBC_WIRE_MAX];
static int avail;
static size_t filled;
static struct obc_decoder rx;

int obc_safe_init(void){return 0;}
int obc_uart_init(void){online=1;return 0;}
int obc_probe_air_ready(void){return mode!=6;}
void obc_probe_start_cancel(int (*fn)(void)){assert(!fn());}
uint8_t obc_probe_report(unsigned page,uint8_t b[8]){
    assert(page<210);memset(b,page,8);return 0;
}
int obc_uart_step(uint8_t *b,const uint8_t *p,size_t n,size_t *sent){
    if(!online){*sent=n;return 0;}
    *sent=0;
    if(avail){*b=byte;avail=0;return 1;}
    if(n){
        *sent=n<3?n:3;assert(filled+*sent<=sizeof out);
        memcpy(out+filled,p,*sent);filled+=*sent;
    }
    return 0;
}
static void send_frame(unsigned seq,const uint8_t *cmd){
    uint8_t buf[OBC_WIRE_MAX];
    int n=obc_encode(buf,sizeof buf,USB28_SESSION,seq,cmd,4u+cmd[3],1);
    assert(n>0);
    for(int j=0;j<n;j++){
        avail=1;byte=buf[j];assert(!obc_service() && !avail);
    }
    mbedtls_platform_zeroize(buf,sizeof buf);byte=0;
}
static const uint8_t *receive_frame(unsigned seq,unsigned size,unsigned status){
    assert(link.pending && !filled);
    while(link.pending){size_t left=link.pending;assert(!obc_service() && link.pending<left);}
    obc_reset(&rx,USB28_SESSION,seq);
    int n=0;
    for(size_t i=0;i<filled;i++){
        n=obc_feed(&rx,out[i],0);assert(n>=0 && (!n || i+1==filled));
    }
    const uint8_t *h=obc_payload(&rx);
    if(n!=(int)size || h[6]!=status)
        fprintf(stderr,"seq=%u expected=%u/%u got=%d/%u\n",seq,size,status,n,h[6]);
    assert(n==(int)size && h[0]==4 && h[1]==14 && h[2]+3u==size && h[3]==1 && h[6]==status);
    filled=0;return h;
}
static void erased(void){
    uint8_t zero[OBC_RAW_MAX]={0};
    assert(!link.query.saved && !memcmp(link.query.previous,zero,sizeof zero) && !memcmp(link.query.rx.raw,zero,sizeof zero));
}
extern unsigned scenario,started,reads;
int main(int argc,char **argv){
    assert(argc==2);scenario=atoi(argv[1]);assert(scenario<=14 && !obc_boot());
    uint8_t page[]={1,0x14,0xfc,8,1,2,3,4,97,98,99,0};
    uint8_t diag[]={1,0x18,0xfc,8,1,2,3,4,5,0,0,0};
    send_frame(1,(uint8_t[]){1,9,16,0});receive_frame(1,13,0);
    for(unsigned i=0;i<210;i++){page[11]=i;send_frame(i+2,page);receive_frame(i+2,23,0);}
    assert(!link.query.air && !link.query.secure && link.query.bond);
    uint8_t request[66]={1,0x1a,0xfc,62};
    memcpy(request+60,(uint8_t[]){34,0,0,0,0,2},6);
    memcpy(request+4,page+4,7);request[11]=4;
    assert(fread(request+12,1,48,stdin)==48);
    send_frame(212,request);mbedtls_platform_zeroize(request,sizeof request);erased();
    const uint8_t *h=receive_frame(212,61,3);
    assert(!obc_air_peer);
    assert(h[14]==(scenario!=5) && h[15]==5 && started==1);
    if(scenario && scenario<=11)assert(h[45]==16 && h[46]==5 && h[47]==4 && h[51]==34 && !memcmp(h+37,"\x8c\xff\xff\xff",4));
    if(scenario<5 || scenario>10)assert(fwrite(h,1,61,stdout)==61);
    unsigned before=reads;
    if(scenario==9)diag[1]=0x19;
    send_frame(213,diag);h=receive_frame(213,scenario?7:59,scenario?12:0);
    if(scenario<5 || scenario>10)assert(fwrite(h,1,scenario?7:59,stdout)==(scenario?7u:59u));
    diag[1]=0x19;
    if(scenario==7)diag[4]^=2;
    if(scenario==8)diag[8]^=2;
    if(scenario==10)diag[3]=7;
    send_frame(214,diag);
    unsigned n=(scenario<5 || scenario>10)?61:7;
    h=receive_frame(214,n,(scenario<5 || scenario>10)?0:scenario==10?18:12);
    assert(h[4]==0x19 && h[5]==0xfc);
    if(scenario<5 || scenario>10){
        assert(!memcmp(h+7,diag+4,8));
        const unsigned stage[]={8,1,3,4,5,0,0,0,0,0,0,3,2,6,7};
        assert(h[15]==16+stage[scenario]);
        uint8_t copy[61];memcpy(copy,h,n);
        send_frame(214,diag);assert(!memcmp(copy,receive_frame(214,n,0),n));
        assert(fwrite(copy,1,n,stdout)==n);
    }
    send_frame(215,diag);receive_frame(215,7,scenario==10?18:12);
    assert(started==1 && reads==before);
}
