#include "obc_air_cmd.c"
#include <stdio.h>
#include <stdlib.h>
#include <assert.h>

enum { CONTROL, SNAP, HANDOFF, QUERY, MODE };
unsigned scenario, consumed, snapshot, cfg, query, mode, halt, tx;
static unsigned cfg_reads, query_reads, mode_reads;
static uint64_t timer;
unsigned started,reads;
uint64_t obc_timer_ticks(void){return ++timer;}
uint32_t obc_read32(uintptr_t a){
    reads++;
    if(!started){
        if(a==0x43c501a8)return 0x53432401;
        if(a==0x43c20010)return 0xc6e2016c;
        assert(a==0x43c2002c);return 32;
    }
    assert(!halt || a==0x43c2002c);
    switch(a){
        case 0x43c2017c:return 0x80830160;
        case 0x43c50098:return 0x41520101;
        case 0x43c500a4:return 0x41540101;
        case 0x43c50018:return 0xe0000006;
        case 0x43c5001c:case 0x43c50024:return 5;
        case 0x43c5009c:return 8;
        case 0x43c500a8:return 1;
        case 0x43c500ac:case 0x43c500b0:return 27;
        case 0x43c50080:return consumed ? 0 : 27;
        case 0x43c500a0:return consumed ? 27 : 26;
        case 0x43c500cc:return (34u<<8)|(17u<<3)|7;
        case 0x43c500d0:case 0x43c500d4:case 0x43c500d8:case 0x43c500dc:
        case 0x43c500e0:case 0x43c500e4:case 0x43c500e8:return 0;
        case 0x43c50020:return snapshot ? 6 : 4;
        case 0x43c50028:return 0xffc7;
        case 0x43c5002c:return 0x00000022;
        case 0x43c50030:return 0x00010200;
        case 0x43c50034:case 0x43c50038:case 0x43c5003c:case 0x43c50040:
        case 0x43c50044:case 0x43c50078:case 0x43c50100:case 0x43c20154:return 0;
        case 0x43c50050:return 0x4e01017f;
        case 0x43c50120:return 0x53510101;
        case 0x43c50124:return scenario==12?0:0x12;
        case 0x43c50074:return 1u<<25;
        case 0x43c50058:case 0x43c5005c:case 0x43c50060:case 0x43c500b8:case 0x43c500c0:return 0;
        case 0x43c20110:return 11;
        case 0x43c20100:return cfg==8?1:2*cfg+1;
        case 0x43c20104:return cfg==8?8:0;
        case 0x43c20108:cfg_reads++;return scenario==HANDOFF?0:8;
        case 0x43c2002c:return halt?32:cfg<8||scenario==HANDOFF||scenario==11?0:scenario==13&&mode_reads?8:4;
        case 0x43c20178:if(!mode)return 0x33;mode_reads++;return scenario==MODE?0x30:0x43;
        case 0x43c20170:if(!query)return 0;query_reads++;return scenario==QUERY?1:6;
        case 0x43c20028:return tx==10?0x80000001u:0;
        case 0x43c20020:return scenario==14?0:2*tx+1;
        default:fprintf(stderr,"unhandled read %08x\n",(unsigned)a);abort();
    }
}
void obc_write32(uintptr_t a,uint32_t v){
    assert(!halt);
    if(a==0x43c50080){assert(v==27 && !consumed);consumed=1;return;}
    if(a==0x43c50020){assert(v==1 && !snapshot);snapshot=1;if(scenario==SNAP || (scenario>=5 && scenario<=10))timer+=OBC_TICKS_PER_SECOND/500u;return;}
    if(a==0x43c2002c){assert(v==1);halt=1;return;}
    if(a>=0x43c20120 && a<=0x43c2013c){assert(a==0x43c20120+4*cfg);cfg++;return;}
    if(a==0x43c2016c){assert(v==8 && !query);query=1;return;}
    if(a==0x43c20174){assert(v==4 && !mode);mode=1;return;}
    if(a>=0x43c20040 && a<=0x43c20064){assert(a==0x43c20040+4*tx);tx++;return;}
    fprintf(stderr,"unhandled write %08x\n",(unsigned)a);abort();
}
int obc_safe_check(void){return 0;}
int obc_temp_check(void){return 0;}
int obc_run_air(struct obc_start *r,const struct obc_air_task *a){
    assert(!started++ && a->secure);r->stage=MEASURE;
    *a->window=(struct obc_window_diag){.task=5,.stopped=scenario!=5,.status=5,.start_tx={{40,359},3},.stop_tx={{359,scenario==6?358:359},3}};
    last=(struct obc_air_link){.task=5,.flags=0xffc7,.reply=127};
    sequence=2;secure_required=1;
    link=(struct obc_air_lmp){.cancel=cancel,.trace={.host_accept=1,.packets=26,.tx_op=6},
        .accepted=1,.local=1,.peer=1,.flight=7,.lmp_acked=26,
        .queue={.task=5,.epoch=8,.tx_pending=27,.rx_last=26},
        .sc={.task=5,.epoch=8,.attempt=2,.phase=4,.lt=1,.deadline=7ull*OBC_TICKS_PER_SECOND}};
    int rc=a->step(5);
    assert(consumed && snapshot && link.lmp_acked==27 && !link.encrypted);
    if(scenario==CONTROL){
        assert(!rc && !halt && tx==10 && cfg==8 && query && mode && link.sc.ticket.epoch==8);
        assert(watch.task==5 && !watch.closed && !watch.flags);
        return -EIO;
    }
    if(scenario>=12){
        assert(rc==(scenario==12?-ESTALE:-EIO) && link.failed && !link.sc.ticket.epoch && !tx && !watch.task);
        assert(scenario==12?(!cfg && !halt):(mode && halt));
        return -EIO;
    }
    assert(rc==-ETIMEDOUT && link.failed && !link.sc.ticket.epoch && !tx && !watch.task);
    if(scenario==SNAP)assert(!cfg && !halt);
    if(scenario==HANDOFF)assert(cfg==8 && cfg_reads==16384 && !query && halt);
    if(scenario==QUERY)assert(query_reads==16384 && !mode && halt);
    if(scenario==MODE)assert(mode_reads==65535 && halt);
    return -EIO;
}
