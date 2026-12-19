#include "obc_service.c"
#include "mbedtls/platform_util.h"
#include <assert.h>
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
void query_watch(unsigned scenario,unsigned test,const unsigned *io,const unsigned *runs){
    mode=scenario>15?scenario-15:0;
    assert(mode<=9 && !obc_boot());
    const uint8_t id[]={1,9,16,0};
    uint8_t page[]={1,0x14,0xfc,8,7,0,0,0,0x7d,0x7e,1,0};
    uint8_t readback[]={1,0x18,0xfc,8,7,0,0,0,3,0,0,0,0};
    send_frame(1,id);
    assert(!memcmp(receive_frame(1,13,0)+4,id+1,2));
    for(unsigned i=0;i<210;i++){
        page[11]=i;send_frame(i+2,page);
        assert(!memcmp(receive_frame(i+2,23,0)+7,page+4,8));
    }
    if(mode==7){
        send_frame(212,readback);receive_frame(212,7,12);
    }else{
        uint8_t request[66]={1,0x1a,0xfc,62};
        memcpy(request+60,(uint8_t[]){34,0,0,0,0,2},6);
        memcpy(request+4,page+4,7);request[11]=4;
        if(mode==5)request[10]^=1;
        assert(fread(request+12,1,48,stdin)==48);
        send_frame(212,request);mbedtls_platform_zeroize(request,sizeof request);erased();
        if(mode==8){
            size_t held=link.pending;send_frame(213,readback);
            assert(held && held==link.pending && link.query.rx.expected==213 && link.query.executed==212);
        }
        if(mode==5 || mode==6)receive_frame(212,7,18);
        else{
            const uint8_t *e=receive_frame(212,61,test==4?0x44:3);
            assert(!memcmp(e+4,"\x1a\xfc",2) && !memcmp(e+7,page+4,7));
            assert(e[14]==(test!=11) && !memcmp(e+15,readback+8,4));
            assert(!link.query.air && !link.query.secure);
            if(test!=3 && test!=4 && test!=5)assert(!memcmp(e+57,"\x60\x01\x83\x80",4));
        }
        erased();
    }
    assert(*runs==(mode!=5 && mode!=6 && mode!=7));
    unsigned before=*io,seq=213;
    if(mode==1)readback[7]^=0x80;
    if(mode==2)readback[11]^=0x80;
    if(mode==3)readback[3]=7;
    if(mode==4)readback[3]=9;
    if(mode==9){send_frame(seq,id);receive_frame(seq++,13,0);}
    unsigned denied=(mode==3 || mode==4)?18:((mode && mode!=8) || test==11 || test==12)?12:0;
    send_frame(seq,readback);
    const uint8_t *h=receive_frame(seq,denied?7:59,denied);
    assert(h[4]==0x18 && h[5]==0xfc && link.query.executed==seq);
    if(!denied){
        uint8_t data[OBC_ACK_REPORT_SIZE],copy[59];
        assert(!obc_air_watch_report(7,3,data) && !memcmp(h+7,readback+4,8) && !memcmp(h+15,data,sizeof data));
        memcpy(copy,h,sizeof copy);
        send_frame(seq,readback);assert(!memcmp(copy,receive_frame(seq,59,0),59));
        readback[8]^=1;send_frame(seq,readback);readback[8]^=1;
        assert(!link.pending && link.query.executed==seq);
        send_frame(seq+1,readback);receive_frame(seq+1,7,12);
        const uint8_t repeat[]={1,0x16,0xfc,8,7,0,0,0,0x7d,0x7e,1,3};
        send_frame(seq+2,repeat);receive_frame(seq+2,7,12);
    }
    assert(*io==before && *runs<=1);
    printf("PASS wire=%u status=%u runs=%u extra_mmio=%u\n",scenario,denied,*runs,*io-before);
}
