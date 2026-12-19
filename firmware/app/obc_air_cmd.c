#include "mbedtls/platform_util.h"
#include "obc_air_result.h"
#include "obc_ack_watch.h"
#include "obc_start_diag.h"
#include "br_dm1_delivery.h"
#include "br_ram_seed.h"
#include "obc_platform.h"
#include "obc_air_link.h"
#include "obc_window_diag.h"
#include "obc_start.h"
#include "obc_frame.h"
#include "obc_uart.h"
#include "obc_temp.h"
#include "obc_safe.h"
#include <errno.h>

static struct obc_decoder control;
static struct obc_air_link last;
static const struct obc_window_diag *air_window;
static int cancelled;

#include "obc_air_lmp.h"
#include <string.h>
static struct obc_decoder channel;
static struct obc_air_lmp link;
static struct obc_ack_watch watch;
static uint32_t watch_stream;
static struct br_delivery pair_owner;
static const uint8_t sc_masks[3][8]={{4,0,0,0,0,4,24,128},{9},{0,3}};
static const uint8_t local_address[6]={2,130,0,192,222,66};
const uint8_t *obc_air_peer;
static uint8_t wire[OBC_WIRE_MAX];
static unsigned key_request,notified;
static uint32_t control_seq;
static unsigned decision,secure_required,encryption_reported;
static unsigned offset,length,sequence,requested,connected,received,reported,finish,outstanding;

static int emit(const uint8_t *h,unsigned n)
{
    int count=obc_encode(wire,sizeof wire,channel.session,++sequence,h,n,0);
    if (count<0) {obc_air_fault(&link.trace,AIR_EMIT,count);return count;}
    offset=0;length=count;
    return 0;
}

static int input(const uint8_t *h,int n)
{
    if (finish) return -EPROTO;
    if(link.binding==OBC_RECONNECT && key_request){
        if(key_request!=2 || offset!=length || n!=26 || !link.waiting || link.key_valid ||
           memcmp(h,"\x01\x0b\x04\x16",4) || memcmp(h+4,obc_air_peer,6) || !memcmp(h+10,(uint8_t[16]){0},16))return -EPROTO;
        for(unsigned i=0;i<16;i++)link.link_key[i]=h[25-i];
        link.key_valid=1;
        key_request=3;
        int rc=obc_lmp_decide(&link,1);
        if(!rc){link.trace.host_accept=1;link.trace.accepted_at=obc_timer_ticks();}
        return rc;
    }
    if (h[0]==1 && n==11 && h[2]==4 && requested && link.waiting && !memcmp(h+4,obc_air_peer,6)) {
        if (h[1]==9 && h[10]==1) {
            if(link.binding==OBC_RECONNECT){key_request=1;return 0;}
            int rc=obc_lmp_decide(&link,1);
            if(!rc){link.trace.host_accept=1;link.trace.accepted_at=obc_timer_ticks();}
            return rc;
        }
        if (h[1]==10 && h[10]==15) return obc_lmp_decide(&link,0);
    }
    if (n==10 && h[0]==1 && (h[1]==0x2c || h[1]==0x2d) && h[2]==4 && h[3]==6 &&
        link.prompt_attempt && !decision && offset==length && !memcmp(h+4,obc_air_peer,6)) {
        decision=h[1];
        return 0;
    }
    if (secure_required && (encryption_reported!=2 || !link.encrypted)) return -EPROTO;
    if (!connected || !obc_lmp_ready(&link) || link.tx.size || outstanding ||
        reported!=link.data_acked) return -EPROTO;
    if (h[0]==2 && h[1]==1 && (h[2]==16 || h[2]==32) && n>=6 && n<=32) {
        unsigned size=n-5;
        outstanding=1;
        link.tx=(struct obc_air_packet){.size=size+1,.dh1=size>17,.data={(size<<3)|4u|(h[2]>>4)}};
        memcpy(link.tx.data+1,h+5,size);
        return 0;
    }
    if (n==4 && !memcmp(h,"\x01\x17\xfc\x00",4) && received && reported && offset==length) {
        finish=1;
        return 0;
    }
    return -EPROTO;
}

static int stop_input(unsigned site,int rc)
{
    obc_air_fault(&link.trace,site,rc);
    link.trace.ended=obc_timer_ticks();
    return cancelled=1;
}

static int cancel(void)
{
    if (cancelled) return 1;
    for (unsigned i=0;i<64;i++) {
        uint8_t byte;
        size_t sent;
        int got=obc_uart_step(&byte,wire+offset,length-offset,&sent);
        if (got<0) return stop_input(AIR_UART,got);
        offset+=sent;
        if(sent && offset==length && encryption_reported==1)encryption_reported=2;
        if(sent && offset==length)mbedtls_platform_zeroize(wire,length);
        if (!got) break;
        int n=obc_feed(&control,byte,1);
        if (n>0) {
            control.expected=control_seq;
            if (n==4 && !memcmp(obc_payload(&control),"\x01\x15\xfc\x00",4)) return stop_input(AIR_CANCEL,-ECANCELED);
        }
        if(n || byte==0x7e)mbedtls_platform_zeroize(control.raw,sizeof control.raw);
        n=obc_feed(&channel,byte,1);
        if(n<0)mbedtls_platform_zeroize(channel.raw,sizeof channel.raw);
        if(n>0){
            int rc=input(obc_payload(&channel),n);
            mbedtls_platform_zeroize(channel.raw,sizeof channel.raw);
            if(rc)return stop_input(AIR_HOST,rc);
        }
    }
    return 0;
}

static int run_step(uint32_t task)
{
    link.trace.where=AIR_PAGE;
    if (!sequence) {
        uint8_t h[]={4,255,5,24,0,0,0,0};
        for (unsigned i=0;i<4;i++) h[4+i]=(uint8_t)(task>>(8*i));
        return emit(h,sizeof h);
    }
    if (sequence==1 && offset!=length) return 0;
    if (!link.queue.epoch) {
        int rc=obc_air_page_snapshot(task,cancel,&last);
        if (rc) return rc;
        if (last.reply&128u) return -EIO;
        if ((last.flags&3u)!=3u || !last.epoch || last.reply!=127u) return 0;
        if(last.task!=task || !last.lt || last.lt>7)return -ESTALE;
        if(link.seed){
            struct br_route route={task,last.epoch,channel.session};
            uint8_t remote[6];
            for(unsigned i=0;i<6;i++)remote[i]=obc_air_peer[5-i];
            uint64_t now=obc_timer_ticks();
            if(br_delivery_open(&pair_owner,route,BR_LINK_PERIPHERAL,local_address,remote,
                                now,air_window->air_deadline))return -EPROTO;
            link.pair=&pair_owner;
            link.masks=sc_masks;
        }
        link.lt=last.lt;
        link.queue=(struct obc_air_acl){.task=task,.epoch=last.epoch};
    }
    link.trace.where=AIR_TASK;
    if (task!=link.queue.task) return -ESTALE;
    int rc=obc_lmp_step(&link);
    if (rc) return rc;
    if (offset!=length) return 0;
    if (finish) return 1;
    if (link.waiting && !requested) {
        uint8_t h[]={4,4,10,0,0,0,0,0,0,0,0,0,1};
        for (unsigned i=0;i<3;i++) h[9+i]=(uint8_t)(last.cod>>(8*i));
        memcpy(h+3,obc_air_peer,6);requested=1;
        return emit(h,sizeof h);
    }
    if(key_request==1){
        uint8_t h[9]={4,0x17,6};
        memcpy(h+3,obc_air_peer,6);key_request=2;
        return emit(h,sizeof h);
    }
    if(key_request==3){
        uint8_t h[13]={4,14,10,1,11,4,0};
        memcpy(h+7,obc_air_peer,6);key_request=0;
        return emit(h,sizeof h);
    }
    if (decision) {
        uint8_t reply[13]={4,14,10,1,decision,4,0};
        link.trace.where=AIR_CONFIRM;
        rc=obc_lmp_confirm(&link,decision==0x2c);
        decision=0;
        if(rc)return rc;
        memcpy(reply+7,obc_air_peer,6);
        return emit(reply,sizeof reply);
    }
    if(link.pair){
        uint8_t prompt[13]={4,0x33,10};
        link.trace.where=AIR_PROMPT;
        rc=obc_lmp_prompt(&link,prompt+9);
        if(rc<0)return rc;
        if(rc){
            memcpy(prompt+3,obc_air_peer,6);
            rc=emit(prompt,sizeof prompt);
            mbedtls_platform_zeroize(prompt,sizeof prompt);
            return rc;
        }
    }
    link.trace.where=AIR_HOST_STATE;
    if (!obc_lmp_ready(&link)) return 0;
    if (secure_required!=!!link.encrypted) return -EPROTO;
    if (!connected) {
        uint8_t h[]={4,3,11,0,1,0,0,0,0,0,0,0,1,0};
        h[13]=!!link.encrypted;
        memcpy(h+6,obc_air_peer,6);connected=1;
        return emit(h,sizeof h);
    }
    if (secure_required && !encryption_reported) {
        uint8_t h[]={4,8,4,0,1,0,2};
        if (!link.first_attempts || !link.sc.ticket.epoch) return -EPROTO;
        rc=emit(h,sizeof h);
        if (!rc) encryption_reported=1;
        return rc;
    }
    if(link.binding==OBC_BIND && !notified){
        uint8_t h[26]={4,0x18,23};
        if(!link.key_valid || encryption_reported!=2 || !link.encrypted)return -EPROTO;
        memcpy(h+3,obc_air_peer,6);
        for(unsigned i=0;i<16;i++)h[9+i]=link.link_key[15-i];
        h[25]=8;
        rc=emit(h,sizeof h);
        mbedtls_platform_zeroize(h,sizeof h);
        mbedtls_platform_zeroize(link.link_key,16);
        link.key_valid=0;notified=1;
        return rc;
    }
    if (reported!=link.data_acked) {
        uint8_t h[]={4,19,5,1,1,0,1,0};
        reported++;outstanding=0;
        return emit(h,sizeof h);
    }
    if (link.rx.size) {
        uint8_t h[32]={2,1,(link.rx.data[0]&3u)<<4,link.rx.size-1,0};
        memcpy(h+5,link.rx.data+1,h[3]);
        link.rx.size=0;received++;
        return emit(h,5+h[3]);
    }
    return 0;
}

static int step(uint32_t task)
{
    int rc=run_step(task);
    if(secure_required && !watch.closed){
        if(rc || link.encrypted)obc_ack_watch_end(&watch);
        else if(link.sc.ticket.epoch && !link.events.next)
            obc_ack_watch_poll(&watch,link.queue.task,link.queue.epoch,link.sc.deadline);
    }
    if(rc){
        obc_air_fault(&link.trace,link.trace.where,rc);
        if(!link.trace.ended)link.trace.ended=obc_timer_ticks();
    }
    return rc;
}

static inline void obc_air_trace_pack(uint8_t out[OBC_AIR_RESULT_SIZE],const struct obc_air_lmp *s)
{
    _Static_assert(OBC_AIR_RESULT_SIZE==47,"air trace layout");
    const struct obc_air_trace *t=&s->trace;
    uint32_t us=UINT32_MAX;
    if(t->host_accept && t->ended>=t->accepted_at){
        uint64_t delta=t->ended-t->accepted_at;
        if(delta<=11ull*OBC_TICKS_PER_SECOND)us=(uint32_t)(delta*1000000ull/OBC_TICKS_PER_SECOND);
    }
    uint8_t *b=out+23;
    for(unsigned i=0;i<4;i++){
        b[i]=(uint8_t)((uint32_t)t->error>>(8*i));
        b[4+i]=(uint8_t)(us>>(8*i));
    }
    b[8]=t->site;b[9]=t->phase;b[10]=t->detail;b[11]=t->progress;
    if(t->site==AIR_CCM_PRE_ACK || t->site==AIR_CCM_POST_ACK){
        const struct obc_session_diag *d=&t->session;
        b[12]=d->cause;b[13]=d->words;b[14]=d->cfg;b[15]=d->probe;
        b[16]=d->mode;b[17]=d->generation;b[18]=d->config_status;b[19]=d->event_status;
        if(d->cause>=SESSION_CONFIG && (d->first_fault>>31)){
            b[12]|=0x80;
            for(unsigned i=0;i<4;i++)b[20+i]=(uint8_t)(d->first_fault>>(8*i));
            return;
        }
    }else{
        b[12]=t->llid;
        if(t->llid && t->phase!=7)
            b[12]|=0x80u|(t->first_empty<<4)|(t->rx_meta<<2);
        b[13]=t->length;b[14]=t->rx_op;b[15]=t->rx_ext;
        b[16]=t->tx_op;b[17]=t->tx_ext;
        if(t->phase==7 && (t->detail&0x80)){
            b[18]=t->acl_state;
            b[19]=t->acl_pending | ((1u+t->afh_seen_mode)<<6);
        }
        else if(t->phase>=BR_IO && t->phase<=BR_AUTH && t->signal_state &&
                (t->llid==1 || t->llid==2) && !s->flight && !s->action){
            b[14]=(uint8_t)t->signal_value;b[15]=(uint8_t)(t->signal_value>>8);
            b[18]=t->signal_state;b[19]=t->signal_code;
        }else if(t->phase>=BR_IO && t->phase<=BR_AUTH && !t->signal_state && t->signal_code && !s->flight && !s->action){
            b[18]=0x80u|(t->signal_acked<<6)|t->signal_value;
            b[19]=t->signal_code;
        }else{b[18]=s->flight;b[19]=s->action;}
    }
    uint16_t ack=s->lmp_acked>UINT16_MAX?UINT16_MAX:(uint16_t)s->lmp_acked;
    b[20]=(uint8_t)t->packets;b[21]=(uint8_t)(t->packets>>8);
    b[22]=(uint8_t)ack;b[23]=(uint8_t)(ack>>8);
}

static uint8_t run_air(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream,struct br_ram_seed *seed,unsigned binding,uint32_t seq)
{
    watch_stream=0;
    watch=(struct obc_ack_watch){0};
    obc_start_diag=(struct obc_start_diag){.armed=seed!=NULL};
    if (obc_safe_check() || obc_temp_check()) return 12;
    struct obc_start r={0};
    struct obc_window_diag d={0};
    last=(struct obc_air_link){0};
    if (!stream || stream==USB28_SESSION) return 18;
    decision=cancelled=offset=length=sequence=requested=connected=received=reported=finish=outstanding=0;
    obc_sc_clear(&link.sc);
    link=(struct obc_air_lmp){.cancel=cancel};
    secure_required=seed!=NULL;
    encryption_reported=0;
    link.seed=seed;
    link.binding=binding;
    key_request=notified=0;
    control_seq=seq;
    obc_reset(&channel,stream,1);
    obc_reset(&control,USB28_SESSION,seq);
    const struct obc_air_task air={.window=&d,.secure=secure_required,.cancel=cancel,.step=step};
    air_window=&d;
    int rc=obc_run_air(&r,&air);
    air_window=NULL;
    obc_ack_watch_end(&watch);
    obc_air_fault(&link.trace,AIR_WINDOW,rc);
    if(!link.failed)obc_lmp_trace_state(&link);
    obc_air_trace_pack(result,&link);
    obc_reset(&control,0,0);
    obc_reset(&channel,0,0);
    if(pair_owner.route.task)br_delivery_cancel(&pair_owner,pair_owner.route);
    decision=secure_required=encryption_reported=0;
    mbedtls_platform_zeroize(wire,sizeof wire);
    mbedtls_platform_zeroize(link.link_key,16);
    obc_sc_clear(&link.sc);
    link=(struct obc_air_lmp){.cancel=cancel};
    if (r.reset_error || r.leave_error || r.park_error || r.load.cleanup || obc_safe_check()) d.stopped=0;
    obc_air_result(result,&d,&last);
    if (!d.stopped) return 3;
    if(seed && obc_start_diag.closed && obc_start_diag.task==d.task && d.task==last.task &&
       (d.stop_tx.valid&3u)==3u && d.stop_tx.code[0]==359 && d.stop_tx.code[1]==359)
        obc_start_diag.stream=stream;
    if(seed && watch.closed && watch.task==d.task && d.task==last.task &&
       (d.stop_tx.valid&3u)==3u && d.stop_tx.code[0]==359 && d.stop_tx.code[1]==359)
        watch_stream=stream;
    if (cancelled || rc==-ECANCELED) return 0x44;
    if (rc==-ETIMEDOUT) return 0x10;
    if (!finish || rc || r.stage!=SHUTDOWN || !d.task || d.task!=last.task) return 3;
    return 0;
}

uint8_t obc_air_watch_report(uint32_t stream,uint32_t task,uint8_t out[OBC_ACK_REPORT_SIZE])
{
    if(!out)return 18;
    if(!stream || !task || stream!=watch_stream || task!=watch.task || !watch.closed)return 12;
    obc_ack_watch_pack(&watch,out);
    return 0;
}

uint8_t obc_air_command(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream)
{
    return run_air(result,stream,NULL,0,212);
}

uint8_t obc_air_secure(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream,struct br_ram_seed *seed)
{
    watch_stream=0;
    obc_start_diag.stream=0;
    if(!seed)return 18;
    uint8_t status=12;
    if(seed->remaining && obc_sc_procedures_ready())status=run_air(result,stream,seed,0,212);
    br_ram_close(seed);
    return status;
}

uint8_t obc_air_bond(uint8_t *result,uint32_t stream,struct br_ram_seed *seed,unsigned mode,uint32_t seq,const uint8_t *address)
{
    watch_stream=0;
    obc_start_diag.stream=0;
    if(!seed || !seed->remaining || (mode!=OBC_BIND && mode!=OBC_RECONNECT))return 18;
    if(!obc_sc_procedures_ready())return 12;
    if(!address || obc_air_peer)return 18;
    obc_air_peer=address;
    uint8_t rc=run_air(result,stream,seed,mode,seq);
    obc_air_peer=NULL;
    return rc;
}
