#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include "obc_platform.h"
#include "obc_air_link.h"
const uint8_t *obc_air_peer;
#define BASE 0x43c50000u
static unsigned requested,read_id,read_sense,calls,mode;
uint64_t obc_timer_ticks(void){return mode==4 && requested ? OBC_TICKS_PER_SECOND/500u : 0;}
static int cancel(void){return ++calls==3 && mode==3;}
void obc_write32(uintptr_t a,uint32_t v){assert(!requested && a==BASE+0x20 && v==1);requested=1;}
uint32_t obc_read32(uintptr_t a){
    switch(a){
    case BASE+0x18:return 0xe0000006u;
    case BASE+0x1c:return mode==2 && read_id ? 6:5;
    case BASE+0x20:return requested?6:4;
    case BASE+0x24:return mode==1?4:5;
    case BASE+0x28:return mode>=7 ? 1 : 0xf9c0;
    case BASE+0x2c:return mode==8 ? 0x00000023 : 0x00000022;
    case BASE+0x30:return mode==9 ? 0x10201 : 0x10200;
    case BASE+0x78:case BASE+0x34:case BASE+0x38:case BASE+0x3c:return 0;
    case BASE+0x100:return mode==5?0:0x49440101;
    case BASE+0x104:assert(requested);read_id++;return 0x013f80ac;
    case 0x43c20154u:read_sense++;return mode==6?31:63;
    default:assert(0);return 0;
    }
}
int main(void){
    const int expected[]={0,-ESTALE,-ESTALE,-ECANCELED,-ETIMEDOUT,0,0,0,-EACCES,-EACCES,-EACCES};
    for(mode=0;mode<11;mode++){
        struct obc_air_link out={.task=99};
        requested=read_id=read_sense=calls=0;
        obc_air_peer=mode==10 ? NULL : (const uint8_t[]){34,0,0,0,0,2};
        int rc=obc_air_snapshot(5,cancel,&out);
        assert(rc==expected[mode]);
        if(rc){
            assert(!out.task && !out.id1_diag && !out.id1_valid && !out.tx_sense);
            if(mode==1 || mode==4)assert(!read_id && !read_sense);
            continue;
        }
        assert(out.id1_valid==(mode!=5));
        assert(out.id1_diag==(mode==5?0:0x013f80ac));
        assert(out.tx_sense==(mode!=6));
        assert(out.task==5 && out.flags==(mode>=7?1:0xf9c0));
        assert(read_id==(mode!=5) && read_sense==1);
    }
    puts("SNAPSHOT_PASS 11");
}
