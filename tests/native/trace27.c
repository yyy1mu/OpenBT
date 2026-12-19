#include "obc_air_cmd.c"
#include <assert.h>
#include <stdio.h>
static unsigned test,ack,rx,tx,at,bytes;
static uint64_t ticks;
static uint8_t serial[OBC_WIRE_MAX];
static struct obc_air_packet in,out;
static int error_rx,error_tx,error_ack,busy;
uint64_t obc_timer_ticks(void){return ticks;}
uint32_t obc_read32(uintptr_t a){(void)a;assert(0);return 0;}
void obc_write32(uintptr_t a,uint32_t v){(void)a;(void)v;assert(0);}
int obc_safe_check(void){return 0;}
int obc_temp_check(void){return 0;}
int obc_sc_procedures_ready(void){return 1;}
int obc_uart_step(uint8_t *b,const uint8_t *p,size_t n,size_t *sent){
    (void)p;*sent=n;if(at==bytes)return 0;*b=serial[at++];return 1;
}
int obc_air_page_snapshot(uint32_t task,int (*cb)(void),struct obc_air_link *p){
    assert(!cb());*p=(struct obc_air_link){.task=task,.epoch=8,.lt=2,.flags=0xffc7,.reply=127,.tx_sense=1,.id1_valid=1,.id1_diag=0x013f80ac};return 0;
}
int obc_air_snapshot(uint32_t task,int (*cb)(void),struct obc_air_link *p){return obc_air_page_snapshot(task,cb,p);}
int obc_air_ack(struct obc_air_acl *q){if(error_ack)return error_ack;unsigned a=ack;ack=0;if(a)q->tx_pending=0;return a;}
int obc_air_receive(struct obc_air_acl *q,struct obc_air_packet *p){if(error_rx)return error_rx;if(!rx)return 0;*p=in;rx=0;q->rx_last++;return 1;}
int obc_air_submit(struct obc_air_acl *q,const struct obc_air_packet *p){if(busy)return 0;if(error_tx)return error_tx;assert(!q->tx_pending);out=*p;q->tx_pending=++tx;return 1;}
static int host(const uint8_t *cmd,unsigned size,unsigned seq){
    int n=obc_encode(serial,sizeof serial,7,seq,cmd,size,1);assert(n>0);bytes=n;at=0;return cancel();
}
static int receive(struct obc_air_packet p){in=p;rx=1;return step(5);}
int obc_run_air(struct obc_start *r,const struct obc_air_task *a){
    struct obc_window_diag *d=a->window;
    r->stage=MEASURE;
    *d=(struct obc_window_diag){.task=5,.stopped=1,.status=5,.start_tx={{40,359},3},.stop_tx={{359,359},3},.air_deadline=10ull*OBC_TICKS_PER_SECOND};
    assert(a->secure && !a->step(5) && !a->cancel());
    if(test==8){assert(!a->step(5) && link.queue.task==5);assert(a->step(6)==-ESTALE);return -EIO;}
    if(test>=14 && test<=17){
        assert(!receive((struct obc_air_packet){.size=7,.data={55,74,7}}));
        assert(out.data[1]==76 && tx==1);
        ack=1;
        if(test==14 || test==17){
            int rc=receive((struct obc_air_packet){.size=1,.dh1=1,.seqn=1,.data={5}});
            if(rc)fprintf(stderr,"version ACK then empty ACL rc=%d site=%u llid=%u len=%u ack=%u\n",
                          rc,link.trace.site,link.trace.llid,link.trace.length,link.lmp_acked);
            assert(!rc && !link.rx.size && !link.waiting && !link.accepted && link.lmp_acked==1);
            assert(!receive((struct obc_air_packet){.size=1,.data={1}}));
            assert(tx==1 && !link.rx.size && link.pair->phase==BR_PAGES);
        }
        if(test==14){
            assert(!receive((struct obc_air_packet){.size=10,.seqn=1,.data={79,78,0xbf,0xee,0x49,0xfa,0xdb,0xbf,0x7b,0x87}}));
            assert(tx==2 && out.data[1]==80 && !link.rx.size);
            ack=1;assert(!a->step(5) && link.lmp_acked==2);
        }
        if(test!=17){
            struct obc_air_packet early={.size=2,.seqn=1,.data={13,0}};
            if(test==15)early=(struct obc_air_packet){.size=1,.dh1=1,.data={6}};
            if(test==16)early=(struct obc_air_packet){.size=2,.dh1=1,.data={14,0}};
            assert(receive(early)==-EPROTO && link.failed && !link.rx.size && !link.accepted);
            return -EIO;
        }
    }
    assert(!receive((struct obc_air_packet){.size=10,.data={79,78,0xbf,0xee,0x49,0xfa,0xdb,0xbf,0x7b,0x87}}));
    ack=1;assert(!receive((struct obc_air_packet){.size=13,.data={103,254,3,1,2,11}}));
    ack=1;assert(!receive((struct obc_air_packet){.size=13,.data={103,254,3,2,2,0x58,7}}));
    ack=1;assert(!receive((struct obc_air_packet){.size=2,.data={15,102}}) && link.waiting && !a->cancel());
    uint8_t accept[]={1,9,4,7,17,0,0,0,0,2,1};
    if(test==7){accept[10]=0;assert(host(accept,sizeof accept,1));d->status=4;return -ECANCELED;}
    assert(!host(accept,sizeof accept,1));ticks+=OBC_TICKS_PER_SECOND;
    if(test==3){error_tx=-ESTALE;assert(a->step(5)==-ESTALE);return -EIO;}
    assert(!a->step(5) && out.data[1]==6);
    if(test==4){error_ack=-EIO;assert(a->step(5)==-EIO);return -EIO;}
    ack=1;assert(!a->step(5) && out.data[1]==99);ack=1;
    assert(!receive((struct obc_air_packet){.size=2,.data={15,98}}));
    assert(link.pair && link.pair->phase==BR_IO && link.pair->io.phase==IO_WAIT_REQ);
    if(test>=18){
        struct obc_air_packet info={.size=11,.seqn=1,.data={86,6,0,1,0,10,7,2,0,2,0}};
        uint64_t deadline=link.pair->deadline;
        unsigned baseline=tx;
        if(test==21 || test==22 || test==23 || test==24){
            if(test==21)info.data[3]=64;
            if(test==22)info.data[7]=3;
            if(test==23)info.data[0]=85;
            if(test==24)info.data[6]=0;
            assert(receive(info)==-EPROTO && !link.rx.size && tx==baseline && !connected);
            return -EIO;
        }
        if(test==19){
            assert(!receive((struct obc_air_packet){.size=4,.data={30,6,0,1}}));
            assert(!receive((struct obc_air_packet){.size=1,.data={1}}));
            assert(!receive((struct obc_air_packet){.size=7,.data={55,74,7}}));
            assert(out.data[1]==76);ack=1;assert(!a->step(5));baseline=tx;
            info=(struct obc_air_packet){.size=8,.dh1=1,.data={61,0,10,7,2,0,2,0}};
        }
        if(test==20)info=(struct obc_air_packet){.size=13,.data={102,8,0,1,0,2,9,4,0,17,0,65,0}};
        if(test==31 || test==32){
            busy=test==31;
            assert(!receive(info) && !a->step(5) && link.pair->deadline==deadline);
            unsigned before=tx;assert(before==baseline+(test==32));
            ticks=deadline;busy=0;
            assert(a->step(5)==-ESTALE && link.failed && tx==before && !link.encrypted);
            assert(!connected && !link.sc.task && !link.data_acked && link.lmp_acked==baseline);
            return -EIO;
        }
        if(test==33){
            assert(!receive(info));ack=1;assert(!a->step(5));
            info.data[3]=65;
            assert(receive(info)==-EPROTO && tx==baseline+1 && !connected);
            return -EIO;
        }
        if(test==30){
            assert(!receive((struct obc_air_packet){.size=11,.data={86,6,0,1,0,1,7,2,0,0,0}}));
            assert(tx==baseline && !link.queue.tx_pending && !connected);
            ticks=deadline;assert(a->step(5)==-ESTALE);return -EIO;
        }
        if(test==25)error_tx=-EAGAIN;
        if(test==28){
            busy=1;
            assert(!receive((struct obc_air_packet){.size=15,.data={118,10,0,1,0,8,4,0,0,10,5,2,0,2,0}}));
            assert(!link.queue.tx_pending && tx==baseline);busy=0;
            assert(!a->step(5) && out.size==9 && !memcmp(out.data,(uint8_t[]){70,4,0,1,0,9,4,0,0},9));
            ack=1;assert(!a->step(5) && tx==baseline+2 && out.size==17 && out.data[5]==11 && out.data[6]==5);
            ack=1;assert(!a->step(5) && !link.queue.tx_pending && !link.data_acked && link.lmp_acked==baseline);
            ticks=deadline;assert(a->step(5)==-ESTALE);return -EIO;
        }
        if(test==29){
            assert(!receive(info));link.queue.tx_pending++;
            assert(a->step(5)==-ESTALE && !link.data_acked && !connected);return -EIO;
        }
        if(test==26){
            assert(!receive((struct obc_air_packet){.size=6,.data={47,254,25,1,0,1}}));
            ack=1;assert(!a->step(5) && link.pair->phase==BR_SSP);baseline=tx;
        }
        if(test==27)info.data[9]=3;
        int rc=receive(info);
        if(test==25){assert(rc==-EAGAIN && tx==baseline);return -EIO;}
        if(rc)fprintf(stderr,"post-setup early ACL rc=%d site=%u phase=%u llid=%u len=%u\n",rc,link.trace.site,link.trace.phase,link.trace.llid,link.trace.length);
        assert(!rc && !connected && !link.rx.size && !link.tx.size && !link.encrypted);
        assert(tx==baseline+1 && link.queue.tx_pending && !out.dh1);
        if(test==20)assert(out.size==17 && !memcmp(out.data,(uint8_t[]){134,12,0,1,0,3,9,8,0,0,0,65,0,3,0,0,0},17));
        else if(test==27)assert(out.size==13 && !memcmp(out.data,(uint8_t[]){102,8,0,1,0,11,7,4,0,3,0,1,0},13));
        else assert(out.size==17 && !memcmp(out.data,(uint8_t[]){134,12,0,1,0,11,7,8,0,2,0,0,0,0,0,0,0},17));
        assert(!a->step(5) && tx==baseline+1 && !link.data_acked);
        ack=1;assert(!a->step(5) && !link.queue.tx_pending && !link.data_acked && link.lmp_acked==baseline);
        assert(link.pair->deadline==deadline && !obc_lmp_ready(&link));
        if(test==18 || test==19){
            assert(link.pair->io.phase==IO_WAIT_REQ);
            assert(!receive((struct obc_air_packet){.size=6,.data={47,254,25,1,0,1}}));
            assert(out.data[1]==254 && out.data[2]==26);
            ack=1;assert(!a->step(5) && link.pair->phase==BR_SSP);
        }
        ticks=deadline;assert(a->step(5)==-ESTALE);return -EIO;
    }
    if(test==17){
        uint64_t deadline=link.pair->deadline;
        assert(!receive((struct obc_air_packet){.size=1,.data={1}}));
        assert(link.pair->io.phase==IO_WAIT_REQ && !link.rx.size && link.pair->deadline==deadline);
        ticks=deadline;assert(a->step(5)==-ESTALE);return -EIO;
    }
    if(test==0)assert(receive((struct obc_air_packet){.size=6,.data={47,255,25,1,0,1}})==-EPROTO);
    if(test==1)assert(receive((struct obc_air_packet){.size=7,.data={54,254,25,0xcd,0xde,0xcc,0x42}})==-EPROTO);
    if(test==2){error_rx=-ESTALE;assert(a->step(5)==-ESTALE);}
    if(test==5){d->status=7;return -ETIMEDOUT;}
    if(test==6)assert(receive((struct obc_air_packet){.size=13,.data={103,254,3,2,2,0x58,6}})==-EPROTO);
    if(test==9){assert(!receive((struct obc_air_packet){.size=6,.data={47,254,25,1,0,1}}));error_ack=-ESTALE;assert(a->step(5)<0);}
    if(test==10){assert(!receive((struct obc_air_packet){.size=6,.data={47,254,25,1,0,1}}));ack=1;assert(!a->step(5) && link.pair->phase==BR_SSP);error_rx=-EIO;assert(a->step(5)<0);}
    if(test==11){uint8_t h[]={1,0x15,0xfc,0};int n=obc_encode(serial,sizeof serial,0x4f424328,212,h,sizeof h,1);assert(n>0);at=0;bytes=n;assert(a->cancel());d->status=4;return -ECANCELED;}
    if(test==12){d->stopped=0;d->status=36;d->stop_tx.code[0]=40;}
    if(test==13){assert(receive((struct obc_air_packet){.size=18,.data={143,122,0xcd,0xde,0xcc,0x42}})==-EPROTO);}
    return -EIO;
}
static int entropy(void *ctx,uint8_t *p,size_t n){return fread(p,1,n,ctx);}
static uint32_t u32(const uint8_t *p){return p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;}
int main(int argc,char **argv){
    int receipts=argc==2 && !strcmp(argv[1],"--mock-receipts");
    assert(argc==1 || receipts);
    obc_air_peer=(uint8_t[]){17,0,0,0,0,2};
    setbuf(stdout,NULL);
    for(test=0;test<34;test++){
        struct br_ram_seed seed={0};assert(!br_ram_open(&seed,entropy,stdin));
        ack=rx=tx=at=bytes=error_rx=error_tx=error_ack=0;ticks=333;
        uint8_t result[49];memset(result,0xaa,sizeof result);
        int rc=obc_air_secure(result+1,7,&seed);
        assert(!seed.remaining && !pair_owner.route.task && !link.pair && !link.seed);
        assert(rc==(test==5?16:(test==7 || test==11)?68:3));
        assert(result[0]==0xaa && result[48]==0xaa && result[1]==(test!=12));
        assert(result[15]==0x28 && OBC_AIR_RESULT_SIZE==47);
        const uint8_t *p=result+24;
        const int errors[]={-EPROTO,-EPROTO,-ESTALE,-ESTALE,-EIO,-ETIMEDOUT,-EPROTO,-EPROTO,-ESTALE,-ESTALE,-EIO,-ECANCELED,-EIO,-EPROTO,-EPROTO,-EPROTO,-EPROTO,-ESTALE,-ESTALE,-ESTALE,-ESTALE,-EPROTO,-EPROTO,-EPROTO,-EPROTO,-EAGAIN,-ESTALE,-ESTALE,-ESTALE,-ESTALE,-ESTALE,-ESTALE,-ESTALE,-EPROTO};
        const unsigned sites[]={13,9,8,11,7,0,23,4,2,7,8,5,0,13,9,9,9,6,6,6,6,9,9,9,9,11,6,6,6,7,6,6,6,9};
        if(!receipts)printf("case=%u error=%d site=%u phase=%u detail=%u\n",test,(int32_t)u32(p),p[8],p[9],p[10]);
        assert((int32_t)u32(p)==errors[test] && p[8]==sites[test]);
        if(test==0 || test==1 || test==6 || test==13){
            assert(u32(p+4)==1000000 && p[9]==2 && p[10]==IO_WAIT_REQ && (p[11]&15)==15);
            assert(p[12]==(test==1?0x82:0x83) && p[16]==99 && !p[17] && u32(p+20)==0x00050006);
            if(test==0)assert(p[13]==5 && p[14]==255 && p[15]==25);
            if(test==1)assert(!p[14] && !p[15]);
            if(test==13)assert(p[14]==122 && !p[15]);
        }
        if(test==33)assert(p[18]==0x40 && p[14]==65 && !p[15] && !p[19]);
        if(test==14)assert(p[12]==0xf5 && p[13]==1 && p[16]==80 && u32(p+20)==0x00020005);
        if(test==15 || test==16)assert(p[12]==0x8a && p[13]==test-15 && p[16]==76);
        if(test==17)assert(p[12]==0xf1 && !p[13] && p[9]==2);
        if(test==7 || test==8)assert(u32(p+4)==UINT32_MAX && !(p[11]&1));
        if(test==9)assert(p[9]==2 && p[10]==IO_SEND_RES && p[16]==254 && p[17]==26);
        if(test==10)assert(p[9]==3 && p[10]==BA_PUBLIC);
        if(test==3 || test==4)assert((p[11]&3)==1 && p[9]==1 && p[10]==7);
        if(test==12)assert(result[20]==40 && !result[21]);
        if(receipts){
            assert(putchar(rc)==rc);
            assert(fwrite(result+1,1,OBC_AIR_RESULT_SIZE,stdout)==OBC_AIR_RESULT_SIZE);
        }
    }
    if(!receipts)puts("PASS trace27=34 first error, phase, lengths, privacy, cleanup, ack, cancellation and stop");
}
