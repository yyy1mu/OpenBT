#include "obc_air_cmd.c"
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>

struct sample {uint32_t seq,sync,reply,attempts,ack;};
#include "samples.h"
#define RADIO 0x43c50000u
static unsigned test,writes,seq_reads,busy,available,words,halt,fault,polls,changed;
static uint64_t ticks;
static uint64_t us(unsigned n){return ((uint64_t)n*OBC_TICKS_PER_SECOND+999999)/1000000;}
uint64_t obc_timer_ticks(void){return ticks;}
int obc_safe_check(void){return 0;}
int obc_temp_check(void){return 0;}
static unsigned runs,mmio;
void query_watch(unsigned scenario,unsigned test,const unsigned *io,const unsigned *runs);
uint32_t obc_read32(uintptr_t a){
    mmio++;
    if(!runs){
        if(a==0x43c501a8)return 0x53432401;
        if(a==0x43c20010)return 0xc6e2016c;
        assert(a==0x43c2002c);return 32;
    }
    assert(!halt || a==0x43c2002c);
    if(a>=RADIO){
        assert(!fault && !words && !cancelled && ticks<link.sc.deadline && ++polls<=24);
        const struct sample *s=&input_samples[test==2][writes?writes-1:0];
        switch(a-RADIO){
        case 0x18:return 0xe0000006;
        case 0x1c:return 3;
        case 0x20:return busy?5:6;
        case 0x24:return 3;
        case 0x28:return 0xffc7;
        case 0x58:
            if(writes && test==9)return 0xffff0001;
            if(writes && test==10)return 0x10001;
            return s->sync+(test==13 && writes?0x10001:0);
        case 0x5c:return writes?s->reply+(test==13?1:0):0x10002;
        case 0x60:return 10+writes;
        case 0x74:return 1u<<25;
        case 0x9c:return changed?9:8;
        case 0xb8:return (s->attempts+7+(test==13 && writes))<<16;
        case 0xc0:return s->ack+7;
        case 0x120:return test==15?0:0x53510101;
        case 0x124:
            seq_reads++;
            if(writes && test==6)changed=1;
            if(writes && test==8)return 0;
            return writes?s->seq:0x11;
        default:abort();
        }
    }
    switch(a){
    case 0x43c2017c:return fault?0x80830160:0;
    case 0x43c20110:return fault?0x8000000c:11;
    case 0x43c20104:case 0x43c20108:return 8;
    case 0x43c20100:return fault?32:1;
    case 0x43c20178:return 0x43;
    case 0x43c2002c:return halt?32:fault?32:4;
    case 0x43c200c0:return (words%4)*2+(words<available);
    case 0x43c200c4:return words/4;
    case 0x43c200d0:case 0x43c200d4:case 0x43c200d8:case 0x43c200dc:{
        const uint32_t ack[]={8,1,0,1};
        assert(a==0x43c200d0+4*words && words<available);return ack[words++];
    }
    default:abort();
    }
}
void obc_write32(uintptr_t a,uint32_t v){
    mmio++;
    if(a==0x43c2002c){assert(v==1 && !halt);halt=1;return;}
    assert(a==RADIO+0x20 && v==1 && !halt && !busy && !words && !fault && !cancelled);
    assert(writes<12 && ticks==us(100)+writes*us(50));
    writes++;busy=1;
}
static int at(const struct obc_air_task *a,uint64_t time){
    ticks=time;polls=0;return a->step(3);
}
int obc_run_air(struct obc_start *r,const struct obc_air_task *a){
    assert(!runs++ && a->secure);r->stage=MEASURE;
    *a->window=(struct obc_window_diag){.task=3,.stopped=1,.status=5,.start_tx={{40,359},3},.stop_tx={{359,359},3}};
    last=(struct obc_air_link){.task=3,.flags=0xffc7,.reply=127};
    sequence=2;
    link=(struct obc_air_lmp){.cancel=cancel,.trace={.host_accept=1,.packets=27},.accepted=1,.local=1,.peer=1,
        .queue={.task=3,.epoch=8},.sc={.task=3,.epoch=8,.attempt=2,.phase=6,.lt=1,.deadline=us(1000),.ticket={8,11}}};
    if(test==11)a->window->stopped=0;
    if(test==12)a->window->stop_tx.code[1]=358;
    uint8_t output[OBC_ACK_REPORT_SIZE];
    assert(!at(a,us(95)) && !writes);
    assert(obc_air_watch_report(7,3,output)!=0);
    for(unsigned k=0;k<12;k++){
        uint64_t t=us(100)+k*us(50);
        assert(!at(a,t));assert(!at(a,t+us(1)));
        if(test==3 || test==14){
            assert(writes==1);
            for(available=1;available<=4;available++){
                if(test==14 && available==3){fault=1;break;}
                int rc=at(a,t+us(available*30));
                assert(!rc && words==available && link.encrypted==(available==4) && writes==1 && !polls);
            }
            if(test==3){assert(link.tx_count==1 && link.first_attempts==1 && !halt);return -EIO;}
            break;
        }
        if(test==4 || test==5){
            if(test==4)cancelled=1;
            int rc=at(a,us(test==4?160:1000));
            assert(rc==(test==4?-ECANCELED:-ETIMEDOUT) && !polls && writes==1 && halt);
            return -EIO;
        }
        busy=test==7;
        assert(!at(a,t+us(2)));assert(!at(a,t+us(45)));
    }
    unsigned full=test==1 || test==2 || test==11 || test==12 || test==13;
    if(full)assert(writes==12 && seq_reads==13);
    else assert(writes==(test==15?0:1));
    fault=1;
    assert(at(a,us(710))==-ESTALE && halt && !link.encrypted && words==(test==14?2:0));
    return -EIO;
}
static uint32_t word(const uint8_t *b){return b[0]|(uint32_t)b[1]<<8|(uint32_t)b[2]<<16|(uint32_t)b[3]<<24;}
static void check_summary(void){
    uint8_t guard[46]={0x55},*d=guard+1;guard[45]=0xaa;
    assert(OBC_ACK_REPORT_SIZE==44 && obc_air_watch_report(7,3,NULL)!=0);
    assert(obc_air_watch_report(7,2,d)!=0 && obc_air_watch_report(6,3,d)!=0);
    int rc=obc_air_watch_report(7,3,d);
    assert(guard[0]==0x55 && guard[45]==0xaa);
    if(test==11 || test==12){assert(rc!=0);return;}
    assert(!rc && d[0]==1);
    const uint8_t flags[16]={[3]=16,[4]=16,[5]=16,[6]=1,[7]=8,[8]=2,[9]=4,[10]=4,[14]=16,[15]=2};
    assert(d[1]==flags[test]);
    if(d[1]){
        assert(!word(d+12) && !word(d+16) && !word(d+20) && !word(d+24));
        assert(word(d+4)==word(d+8));
    }else{
        assert(d[2]>=2 && d[2]<=3 && !d[3]);
        assert(word(d+4)>=615 && word(d+4)<=616 && word(d+8)>=59 && word(d+8)<=61);
        assert(word(d+12)==12 && word(d+16)==(test==2?6:0) && word(d+20)==(test==2) && word(d+24)==12);
        assert(word(d+28)==(test==13?0x10001:0) && word(d+32)==(test==13?0x10001:0x10000));
        assert(word(d+36)==12 && word(d+40)==(test==13));
    }
    printf("samples=%u busy=%u edges=%u flags=%u elapsed_us=%u gap_us=%u ",word(d+12),word(d+16),word(d+20),d[1],word(d+4),word(d+8));
}
int main(int argc,char **argv){
    if(argc==3 && !strcmp(argv[1],"--wire")){
        unsigned scenario=atoi(argv[2]);assert(scenario && scenario<=24);
        test=scenario>15?1:scenario;
        query_watch(scenario,test,&mmio,&runs);
        return 0;
    }
    assert(argc==2);test=atoi(argv[1]);assert(test>=1 && test<=15);
    struct br_ram_seed seed={.remaining=1};uint8_t b[49]={0};
    uint8_t rc=obc_air_secure(b+1,7,&seed);
    assert(rc==(test==4?0x44:3) && !seed.remaining);
    check_summary();
    assert(!b[0] && !b[48] && b[1]==(test!=11));
    if(fault){
        assert(b[32]==AIR_CCM_PRE_ACK && b[35]==15 && b[37]==(test==14?2:0));
        assert(!memcmp(b+44,"\x60\x01\x83\x80",4));
    }
    printf("PASS watch=%u\n",test);
}
