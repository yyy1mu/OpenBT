#include "obc_crypto_command.h"
#include "obc_start_diag.h"
#include "obc_platform.h"
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>
#include <errno.h>

enum { RECONNECT, BUSY, PARTIAL, STUCK, STALE, CANCEL, TIMEOUT, BAD_RECEIPT,
       LOST_MODE, BEFORE_CLEAR, MID_WRITE, WRAP, OLD_VALID, CLEARING, LOST_CONFIG, LOST_PROBE, CANCEL_BEFORE, TIME_BEFORE };
static unsigned scenario, gen=10, cfg, epoch, mode, query, halted, blocked, aborts, words, count, valid, observed;
static uint64_t ticks;
uint64_t obc_timer_ticks(void){return ++ticks;}
static int canceled(void){return (scenario==CANCEL && aborts) || (scenario==CANCEL_BEFORE && observed);}
uint32_t obc_read32(uintptr_t addr){
    switch(addr){
    case 0x43c20110:return gen;
    case 0x43c20100:return cfg==8?1:2*cfg+1;
    case 0x43c20104:return cfg==8?epoch:0;
    case 0x43c20108:return scenario==LOST_CONFIG && aborts ? 0:epoch;
    case 0x43c2002c:return halted?32:cfg!=8 || (aborts && scenario==LOST_PROBE)?0:4;
    case 0x43c20178:return mode && !(aborts && scenario==LOST_MODE)?0x43:0x33;
    case 0x43c20170:return query?6:0;
    case 0x43c2017c:return 0;
    case 0x43c20028:return (valid<<31)|count;
    case 0x43c20020:
        if(blocked){
            observed++;
            if(scenario==BEFORE_CLEAR)gen++;
            if(scenario==CLEARING)gen|=0x80000000u;
            if(scenario==TIME_BEFORE)ticks+=50000;
            if(scenario==BUSY)return 0;
            if(scenario==PARTIAL)return 7;
            return 32;
        }
        return 2*words+1;
    default:abort();
    }
}
void obc_write32(uintptr_t addr,uint32_t v){
    assert(!halted);
    if(addr==0x43c2002c){assert(v==1);halted=1;return;}
    if(addr>=0x43c20120 && addr<=0x43c2013c){
        assert(addr==0x43c20120+4*cfg);if(!cfg)epoch=v;cfg++;return;
    }
    if(addr==0x43c2016c){assert(v==epoch);query=1;return;}
    if(addr==0x43c20174){assert(v==4 && query);mode=1;return;}
    if(addr==0x43c20024){
        assert(v==1 && mode && blocked && !words && !aborts && !valid && gen==11);
        aborts++;blocked=scenario==STUCK;
        if(scenario==STALE)gen++;
        if(scenario==TIMEOUT)ticks+=50000;
        if(scenario==BAD_RECEIPT)count++;
        return;
    }
    assert(mode && !blocked && addr==0x43c20040+4*words && words<10);
    if(!words)assert(v==epoch);
    if(words==1)assert(v==1);
    words++;valid=words==10;
    if(valid)count=(count+1)&0x7fffffffu;
    if(aborts && words==4 && scenario==MID_WRITE)blocked=1;
}
static int start(unsigned id){
    struct obc_config_ticket ticket={0};
    obc_start_diag=(struct obc_start_diag){.armed=1,.stream=id};obc_diag_begin(id);
    int rc=obc_start_accept(&ticket,id,1,1,0,0,(uint8_t[16]){0},(uint8_t[8]){0},50000,canceled);
    if(!rc)obc_diag_finish(0);
    assert(rc ? (!ticket.epoch && halted) : (ticket.epoch==id && ticket.generation==gen && !halted));
    uint8_t report[OBC_START_REPORT_SIZE];assert(!obc_air_start_report(id,id,report));
    printf("session=%u rc=%d observed=%u aborts=%u words=%u report=%02x\n",id,rc,observed,aborts,words,report[0]);fflush(stdout);
    if(!rc)assert(report[0]==(id==8?0x18:0x98));
    return rc;
}
int main(int argc,char **argv){
    assert(argc==2);scenario=atoi(argv[1]);
    if(scenario==WRAP)count=0x7ffffffeu;
    assert(start(8)==0 && valid && words==10 && !aborts);
    gen++;cfg=mode=query=words=0;blocked=1;valid=scenario==OLD_VALID;
    int rc=start(9);
    if(scenario==RECONNECT || scenario==WRAP){
        assert(!rc && valid && words==10 && aborts==1 && count==(scenario==WRAP?0u:2u));
    }else{
        assert(rc<0 && words==(scenario==MID_WRITE?4u:0u));
        assert(aborts==(scenario!=BUSY && scenario!=PARTIAL && scenario!=BEFORE_CLEAR && scenario!=OLD_VALID && scenario!=CLEARING && scenario!=CANCEL_BEFORE && scenario!=TIME_BEFORE));
        if(scenario==CANCEL || scenario==CANCEL_BEFORE)assert(rc==-ECANCELED);
        if(scenario==TIMEOUT || scenario==TIME_BEFORE)assert(rc==-ETIMEDOUT);
    }
    printf("PASS %u\n",scenario);
}
