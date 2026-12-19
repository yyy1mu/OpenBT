#include "obc_air_lmp.c"
#include <assert.h>
#include <stdio.h>
static struct obc_rx_packet packet;
static struct obc_event ack;
static unsigned rx,event,busy,nout,sent,errors;
static uint8_t out[17];
static int cancel(void){return 0;}
uint64_t obc_timer_ticks(void){return 123;}
int obc_air_session_live(const struct obc_config_ticket *t){return t->epoch==3;}
int obc_air_session_check(const struct obc_config_ticket *t,struct obc_session_diag *d){(void)d;return obc_air_session_live(t);}
enum obc_event_result obc_event_poll(struct obc_event_reader *r,uint32_t e,struct obc_event *a){(void)r;assert(e==3);*a=ack;unsigned v=event;event=OBC_EVENT_WAIT;return v;}
enum obc_rx_result obc_rx_poll(struct obc_rx_reader *r,uint32_t e,unsigned l,struct obc_rx_packet *p){(void)r;assert(e==3 && l==1);*p=packet;unsigned v=rx;rx=OBC_RX_WAIT;return v;}
enum obc_tx_result obc_tx_submit(uint32_t e,uint32_t id,unsigned lt,unsigned type,unsigned llid,const uint8_t *b,unsigned n){
    assert(e==3 && id && lt==1 && type==3 && llid==3 && n<=sizeof out);
    if(busy)return OBC_TX_BUSY;
    sent++;nout=n;memcpy(out,b,n);return OBC_TX_QUEUED;
}
static struct obc_air_lmp start(unsigned op,unsigned len){
    static const uint8_t masks[3][8]={{4},{9},{0,3}};
    rx=OBC_RX_PACKET;event=OBC_EVENT_WAIT;sent=nout=busy=0;
    packet=(struct obc_rx_packet){.llid=3,.type=3,.length=len,.data={op<<1},.ticket=1};
    ack=(struct obc_event){.ticket=2,.count=1,.attempts=1};
    return (struct obc_air_lmp){.accepted=1,.peer=1,.local=1,.encrypted=1,.cancel=cancel,.tx_count=1,
        .queue={.task=5,.epoch=3},.sc={.task=5,.epoch=3,.ticket={.epoch=3},.lt=1},.masks=masks,
        .peer_caps={.have_maximum=1,.maximum=2,.observed=7},.trace={.phase=7}};
}
#define CHECK(expr) do{if(!(expr)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#expr);errors++;}}while(0)
static void query(unsigned op,unsigned n,unsigned res,unsigned size){
    struct obc_air_lmp s=start(op,n);
    if(op==ESCAPE4){packet.data[1]=3;packet.data[2]=2;packet.data[3]=2;}
    if(op==NAME_REQ)packet.data[1]=2;
    busy=1;
    int rc=encrypted_step(&s);
    if(rc){fprintf(stderr,"query op=%u rc=%d\n",op,rc);errors++;return;}
    CHECK(!sent && !s.pending_id && s.rx_count==1 && s.rx_next==1);
    busy=0;CHECK(!encrypted_step(&s) && sent==1 && s.pending_id==2 && nout==size && out[0]==2*res);
    if(op==NAME_REQ)CHECK(out[1]==2 && out[2]==8 && !memcmp(out+3,"niCore",6) && !out[9]);
    if(op==VERSION_REQ)CHECK(out[1]==7);
    if(op==FEATURES_REQ)CHECK(out[1]==4);
    if(op==ESCAPE4)CHECK(out[1]==4 && out[2]==2 && out[3]==2 && out[5]==3);
    event=OBC_EVENT_ACK;CHECK(!encrypted_step(&s) && !s.pending_id && s.lmp_acked==1 && !s.data_acked && s.tx_count==2 && sent==1);
}
int main(void){
    query(NAME_REQ,2,NAME_RES,17);query(VERSION_REQ,6,VERSION_RES,6);query(FEATURES_REQ,9,FEATURES_RES,9);query(ESCAPE4,12,ESCAPE4,12);
    unsigned char seen[256]={0};
    for(int i=0;i<11;i++){
        struct obc_air_lmp s=start(NAME_REQ,2);
        if(i<4){s.pending_id=2;event=OBC_EVENT_ACK;}
        switch(i){case 0:ack.count++;break;case 1:ack.ticket++;break;case 2:ack.attempts=0;break;case 3:event=OBC_EVENT_INTERRUPTED;break;
        case 4:rx=OBC_RX_INVALID;break;case 5:packet.count++;break;case 6:packet.seqn=1;break;case 7:s.last_rx=1;break;
        case 8:packet.length=1;break;case 9:packet.data[0]=254;packet.data[1]=PING_RES;break;case 10:packet.data[0]=255;packet.data[1]=PING_RES;break;}
        CHECK(encrypted_step(&s)==-EPROTO && !sent);
        CHECK(s.trace.detail>128 && !seen[s.trace.detail]);seen[s.trace.detail]=1;
    }
    struct obc_air_lmp s=start(DETACH,2);packet.data[1]=19;
    CHECK(encrypted_step(&s)==-ECONNRESET && !sent && s.trace.rx_op==14 && !s.trace.rx_ext);
    s=start(NAME_REQ,2);packet.data[0]|=1;CHECK(encrypted_step(&s)==-EPROTO && !sent);
    s=start(FEATURES_REQ,9);packet.data[1]=1;CHECK(encrypted_step(&s)==-EPROTO && !sent);
    s=start(NAME_REQ,2);s.peer=0;CHECK(encrypted_step(&s)==-EPROTO && !sent);
    s=start(ESCAPE4,2);packet.data[1]=PING_REQ;CHECK(!encrypted_step(&s) && sent==1 && out[1]==PING_RES);
    s=start(NAME_REQ,2);s.pending_id=2;CHECK(!encrypted_step(&s) && !sent);
    event=OBC_EVENT_ACK;CHECK(!encrypted_step(&s) && sent==1 && s.data_acked==1 && s.pending_id==3);
    s=start(NAME_REQ,2);packet.llid=2;packet.data[0]=254;packet.data[1]=79;
    CHECK(!encrypted_step(&s) && !s.trace.rx_op && !s.trace.rx_ext && s.rx.size==3 && !sent);
    for(unsigned mode=0;mode<2;mode++){
        s=start(60,16);s.pending_id=2;s.rx_next=packet.seqn=1;
        packet.data[1]=32;packet.data[5]=mode;
        memset(packet.data+6,255,10);packet.data[15]=127;
        int rc=encrypted_step(&s);
        if(rc){fprintf(stderr,"SET_AFH mode=%u rc=%d detail=%u\n",mode,rc,s.trace.detail);errors++;continue;}
        CHECK(s.trace.afh_seen_mode==1+mode);
        CHECK(!sent && s.pending_id==2 && !s.pending_control && !s.rx.size && !s.action && !s.tx.size);
        CHECK(s.rx_count==1 && s.last_rx==1 && !s.rx_next && s.trace.rx_op==120 && s.trace.length==16);
        CHECK(s.tx_count==1 && !s.data_acked && !s.lmp_acked && s.last_authenticated==123);
        event=OBC_EVENT_ACK;rx=OBC_RX_PACKET;
        packet=(struct obc_rx_packet){.llid=2,.type=4,.length=1,.ticket=2,.count=1,.data={7}};
        CHECK(!encrypted_step(&s) && !sent && s.rx.size==2 && s.rx.data[1]==7);
        CHECK(s.data_acked==1 && !s.lmp_acked && s.tx_count==2 && s.rx_count==2 && s.rx_next==1);
    }
    for(unsigned i=0;i<9;i++){
        static const uint8_t capable[3][8]={{0,0,0,0,8}};
        s=start(60,16);
        switch(i){case 0:packet.length=15;break;case 1:packet.data[0]|=1;break;case 2:packet.data[5]=2;break;
        case 3:s.masks=capable;break;case 4:s.peer=0;break;case 5:s.masks=NULL;break;
        case 6:packet.seqn=1;break;case 7:packet.count=1;break;case 8:s.sc.pause.phase=OBC_PAUSE_STOP;break;}
        CHECK(encrypted_step(&s)==-EPROTO && !sent && !s.rx_count);
    }
    if(errors)return 1;
    puts("SET_AFH35T_PASS disabled enabled no_lmp_reply next_acl pending_ack guards=9");
    puts("ENCRYPTED35_PASS queries=4 rejects_distinct=11 detach ping busy pending_acl payload_privacy");return 0;
}
