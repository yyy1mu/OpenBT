#include "obc_air_cmd.c"
#include <assert.h>
#include <stdio.h>
uint64_t obc_timer_ticks(void){return 1;}
int main(void){
    uint8_t accept[]={1,9,4,7,34,0,0,0,0,2,1},reply[26]={1,11,4,22};
    obc_air_peer=accept+4;
    memcpy(reply+4,accept+4,6);
    for(int i=0;i<16;i++)reply[10+i]=i+1;
    link.waiting=1;requested=1;secure_required=1;
    link.binding=OBC_RECONNECT;
    uint8_t wrong[]={1,9,4,7,17,0,0,0,0,2,1};
    assert(input(wrong,11)<0);
    assert(!input(accept,11) && link.waiting && !link.key_valid);
    assert(input(reply,26)<0);
    key_request=2;reply[4]^=1;assert(input(reply,26)<0 && !link.key_valid);reply[4]^=1;
    assert(!input(reply,26) && link.key_valid && !link.waiting && link.trace.host_accept);
    for(int i=0;i<16;i++)assert(link.link_key[i]==16-i);
    assert(input(reply,26)<0);
    struct obc_air_lmp s={.accepted=1,.peer=1,.local=1,.encrypted=1,.rx_next=1,.pending_id=2,
        .pending_control=34,.trace={.host_accept=1,.phase=7,.detail=129,.llid=3,.length=2,
        .rx_op=254,.rx_ext=33,.tx_op=254,.tx_ext=34,.ended=OBC_TICKS_PER_SECOND*5ull}};
    uint8_t result[OBC_AIR_RESULT_SIZE]={0};
    obc_air_fault(&s.trace,AIR_CCM,-EPROTO);s.failed=1;obc_lmp_trace_state(&s);
    obc_air_fault(&s.trace,AIR_WINDOW,-EIO);s.encrypted=0;s.pending_id=0;
    obc_air_trace_pack(result,&s);
    assert(!memcmp(result+31,(uint8_t[]){17,7,129,31,3,2,254,33,254,34,192,98},12));
    for(unsigned mode=1;mode<=2;mode++){
        s.trace.afh_seen_mode=mode;
        obc_air_trace_pack(result,&s);
        assert(result[42]==(34|((1+mode)<<6)));
    }
    puts("PASS USB35T SET_AFH mode and encrypted fault retained after stop");
    puts("PASS HCI request gating, peer, endian and duplicate");
}
