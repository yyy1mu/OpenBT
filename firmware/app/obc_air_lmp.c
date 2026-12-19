#include "mbedtls/platform_util.h"
#include "br_ram_seed.h"
#include "br_dm1_delivery.h"
#include "obc_air_lmp.h"
#include "obc_air_cmd.h"
#include <errno.h>
#include "obc_tx.h"
#include "obc_air_link.h"
#include "obc_start_diag.h"
#include "obc_platform.h"
#include <string.h>

enum { REPLY=1,ACCEPT,REJECT,SETUP,DATA,MODE_REPLY,SIZE_REPLY,PAGE };
enum { NAME_REQ=1,NAME_RES,ACCEPTED,NOT_ACCEPTED,DETACH=7,VERSION_REQ=37,
       VERSION_RES,FEATURES_REQ,FEATURES_RES,SETUP_COMPLETE=49,HOST_REQ=51,SET_AFH=60,ESCAPE4=127 };

static void trace_phase(struct obc_air_lmp *s)
{
    struct obc_air_trace *t=&s->trace;
    const struct br_delivery *d=s->pair;
    if(d){
        t->phase=d->phase;
        t->detail=d->phase==BR_PAGES ? d->pages.seen : d->phase==BR_IO ? d->io.phase :
                  d->phase==BR_SSP ? d->ssp.attempt.state : d->post.auth.step;
    }else{
        t->phase=s->encrypted?7:s->sc.ticket.epoch?6:s->sc.task?5:s->queue.epoch?8:0;
        t->detail=s->encrypted?0x80:s->sc.phase;
    }
}

void obc_lmp_trace_state(struct obc_air_lmp *s)
{
    if(!s->failed)trace_phase(s);
    if(s->encrypted){
        s->trace.acl_state=s->sc.pause.phase | (s->ping_state<<3) | (s->ping_due<<5) |
                           (s->rx_next<<6) | ((!!s->pending_id)<<7);
        s->trace.acl_pending=s->pending_control;
    }
    s->trace.progress=s->trace.host_accept | (s->accepted<<1) | (s->local<<2) | (s->peer<<3) |
        (s->encrypted<<4) | (s->waiting<<5) | ((!!s->queue.tx_pending)<<6) | ((!!s->queue.rx_pending)<<7);
}

static int trace_receive(struct obc_air_lmp *s,struct obc_air_packet *p)
{
    struct obc_air_trace *t=&s->trace;
    t->where=AIR_RX;
    int rc=obc_air_receive(&s->queue,p);
    if(rc==1){
        if(t->packets!=UINT16_MAX)t->packets++;
        t->llid=p->data[0]&3u;
        t->length=p->size?p->size-1:0;
        t->rx_op=t->llid==3 && !p->dh1 && t->length ? p->data[1] : 0;
        t->rx_ext=(t->rx_op>>1)==ESCAPE4 && t->length>=2 ? p->data[2] : 0;
        t->where=AIR_PDU;
        t->rx_meta=(p->dh1<<1)|p->seqn;
        if(!s->sc.task && t->llid==1 && p->size==1 && !(p->data[0]>>3)){
            if(!t->first_empty)t->first_empty=4u|t->rx_meta;
            return 0;
        }
    }
    return rc;
}

static int trace_ack(struct obc_air_lmp *s)
{
    s->trace.where=AIR_ACK;
    int rc=obc_air_ack(&s->queue);
    if(rc<0)obc_air_fault(&s->trace,AIR_ACK,rc);
    return rc;
}

static int trace_submit(struct obc_air_lmp *s,const struct obc_air_packet *p)
{
    s->trace.where=AIR_SUBMIT;
    int rc=obc_air_submit(&s->queue,p);
    if(rc<0)obc_air_fault(&s->trace,AIR_SUBMIT,rc);
    if(rc==1 && (p->data[0]&3u)==3 && !p->dh1 && p->size>=2){
        s->trace.tx_op=p->data[1];
        s->trace.tx_ext=(p->data[1]>>1)==ESCAPE4 && p->size>=3 ? p->data[2] : 0;
    }
    return rc;
}

int obc_lmp_ready(const struct obc_air_lmp *s)
{
    return !s->failed && !s->sc.pause.phase && !s->pair && (s->encrypted || (!s->sc.task && !s->sc.ticket.epoch)) && s->accepted && s->local && s->peer;
}

static uint8_t *reply(struct obc_air_lmp *s,unsigned action,unsigned op,unsigned n)
{
    s->action=action;
    s->response=(struct obc_air_packet){.size=n+1,.data={(n<<3)|7u,op<<1}};
    return s->response.data;
}

int obc_lmp_decide(struct obc_air_lmp *s,int accept)
{
    if (!s->waiting || s->action || (accept!=0 && accept!=1)) return -EINVAL;
    s->waiting=0;
    uint8_t *d=accept?reply(s,ACCEPT,ACCEPTED,2):reply(s,REJECT,NOT_ACCEPTED,3);
    d[2]=HOST_REQ;
    if (!accept) d[3]=0x0f;
    return 0;
}

static int negotiate(struct obc_air_lmp *s,const struct obc_air_packet *p)
{
    s->trace.where=AIR_SC;
    struct obc_air_acl *q=&s->queue;
    unsigned tx=0,rx=0;
    if(!s->accepted || s->flight || q->tx_pending || q->rx_pending || s->tx.size ||
       p->dh1 || (p->data[0]&3u)!=3 || p->size<2 || !s->cancel)return -EPROTO;
    if(p->data[1]==34){
        struct obc_air_link snap;
        obc_diag_begin(q->task);
        int rc=obc_air_snapshot(q->task,s->cancel,&snap);
        if(rc)return rc;
        obc_diag_stage(SC_CONFIG);
        if(snap.task!=q->task || snap.epoch!=q->epoch || snap.lt!=s->sc.lt ||
           (snap.flags&3u)!=3 || snap.reply!=127 || obc_read32(0x43c50120u)!=0x53510101u)
            return -ESTALE;
        uint32_t word=obc_read32(0x43c50124u);
        tx=word&1u;
        rx=(word>>1)&1u;
        s->rx_next=rx;
        if((word&~3u)!=16 || rx!=(p->seqn^1u))return -ESTALE;
    }
    int op=obc_sc_request(&s->sc,q->task,q->epoch,p->data+1,p->size-1,tx,rx,1,s->cancel);
    if(op<0)return op;
    if(op==0)return s->sc.ticket.epoch==q->epoch?0:-ESTALE;
    if(op!=15 && op!=16)return -EPROTO;
    reply(s,op==15?MODE_REPLY:SIZE_REPLY,ACCEPTED,2)[2]=(uint8_t)op;
    return 0;
}

static int challenge(void *,uint8_t *,size_t);

static int feature_step(struct obc_air_lmp *s)
{
    s->trace.where=AIR_FEATURE;
    struct br_delivery *d=s->pair;
    struct br_pages *p=&d->pages;
    if(!s->masks || d->phase!=BR_PAGES || s->flight || s->action)return -EPROTO;
    unsigned respond=p->pending[1]!=0;
    if(!respond && (p->pending[0] || !s->accepted))return 0;
    if(!respond && p->seen==7){
        struct br_identity id={.io=1,.auth=s->binding==OBC_BIND?5:1};
        memcpy(id.address,p->address[0],6);
        if(br_pages_flags(p,d->route.attempt)!=BR_SC_BOTH)return -EPROTO;
        s->peer_caps=p->side[1];
        if(s->binding==OBC_RECONNECT){
            uint64_t now=obc_timer_ticks();
            if(!s->key_valid || !s->seed || p->role!=BR_LINK_PERIPHERAL || d->tx.len ||
               br_post_open(&d->post,d->route,p->role,p->address[0],p->address[1],now,d->deadline) ||
               br_post_reconnect(&d->post,d->route,s->link_key,now,challenge,s->seed))return -EPROTO;
            mbedtls_platform_zeroize(s->link_key,16);
            s->key_valid=0;
            br_pages_clear(p);
            d->auth_draw=challenge;
            d->auth_source=s->seed;
            d->phase=BR_AUTH;
            return 0;
        }
        return br_delivery_io(d,d->route,&id,0,obc_timer_ticks()) ? -EPROTO : 0;
    }
    unsigned page=respond?p->requested[1]:!(p->seen&1)?0:!(p->seen&2)?1:2;
    unsigned ext=respond?p->pending[1]==2:page!=0;
    uint8_t *b=reply(s,PAGE,ext?ESCAPE4:(respond?FEATURES_RES:FEATURES_REQ),ext?12:9);
    b[1]|=!respond;
    if(ext){b[2]=respond?4:3;b[3]=page;b[4]=2;}
    if(page<3)memcpy(b+(ext?5:2),s->masks[page],8);
    return br_delivery_page(d,d->route,b,s->response.size,obc_timer_ticks()) ? -EPROTO : 0;
}

static int peer_setup(struct obc_air_lmp *s,const struct obc_air_packet *p)
{
    s->trace.where=AIR_PAIR_SETUP;
    if(!s->accepted || s->peer || p->dh1 || p->size!=2 || (p->data[0]&0xfbu)!=11 ||
       p->data[1]!=(SETUP_COMPLETE<<1))return -EPROTO;
    s->peer=1;
    return 0;
}

static int identity_reply(struct obc_air_lmp *s,const uint8_t *b)
{
    static const uint8_t name[]="OmniCore";
    if(b[0]==(NAME_REQ<<1)){
        uint8_t *r=reply(s,REPLY,NAME_RES,17);
        r[2]=b[1];r[3]=sizeof name-1;
        if(b[1]<r[3])memcpy(r+4,name+b[1],r[3]-b[1]);
    }else{
        uint8_t *r=reply(s,REPLY,VERSION_RES,6);
        r[2]=(s->pair || s->encrypted)?7:2;
        memset(r+3,255,4);s->version=1;
    }
    return 0;
}

static int process(struct obc_air_lmp *s,const struct obc_air_packet *p)
{
    const uint8_t *d=p->data;
    if(p->size>=2 && (d[0]&3u)==3 && (d[1]>>1)==SETUP_COMPLETE)return peer_setup(s,p);
    if(s->sc.task && s->sc.phase){
        int rc=negotiate(s,p);
        if(p->size>=2 && d[1]==34)obc_diag_finish(rc);
        return rc;
    }
    if ((d[0]&3u)!=3) {
        if (!obc_lmp_ready(s)) return -EPROTO;
        if (p->size>1) s->rx=*p;
        return 0;
    }
    unsigned op=d[1]>>1,n=p->size-1;
    uint8_t *r;
    if (op==DETACH && n==2) return -ECONNRESET;
    if(s->pair && (op==FEATURES_REQ || op==FEATURES_RES ||
       (op==ESCAPE4 && n>=2 && (d[2]==3 || d[2]==4)))){
        struct br_delivery *pair=s->pair;
        if(pair->phase!=BR_PAGES || br_delivery_receive(pair,pair->route,s->queue.rx_last,
           p->dh1,d,p->size,obc_timer_ticks()))return -EPROTO;
        return 0;
    }
    if (d[1]&1u) return -EPROTO;
    unsigned reason=0x1e;
    switch (op) {
    case NAME_REQ: case VERSION_REQ:
        if(n!=(op==NAME_REQ?2:6))break;
        return identity_reply(s,d+1);
    case FEATURES_REQ:
        if (n!=9) break;
        reply(s,REPLY,FEATURES_RES,9)[9]=128;s->features=1;
        return 0;
    case ESCAPE4:
        if (n<2) return -EPROTO;
        if (d[2]!=3 || n!=12) {
            if (d[2]==2) return -EPROTO;
            r=reply(s,REPLY,ESCAPE4,5);
            r[2]=2;r[3]=ESCAPE4;r[4]=d[2];r[5]=d[2]==3?0x1e:0x19;
            return 0;
        }
        r=reply(s,REPLY,ESCAPE4,12);
        r[2]=4;r[3]=d[3];s->extended=1;
        if (!d[3]) r[12]=128;
        return 0;
    case HOST_REQ:
        if (n!=1) break;
        if (s->accepted) { reason=0x24;break; }
        s->waiting=1;
        return 0;
    case ACCEPTED: case NOT_ACCEPTED: return -EPROTO;
    default: reason=0x19;
    }
    r=reply(s,REPLY,NOT_ACCEPTED,3);
    r[2]=op;r[3]=reason;
    return 0;
}

enum { PING_IDLE,PING_SENT,PING_WAIT,PING_EARLY };
enum { RESUME_REPLY=17,PAUSE_REPLY=23,PING_REQ=33,PING_RES=34,PAUSE_AES=66 };
#define PING_INTERVAL ((OBC_TICKS_PER_SECOND+1ull)/2)

static int query_reply(struct obc_air_lmp *s,const uint8_t *b,unsigned n)
{
    if(!n || (b[0]&1u) || s->action)return -EPROTO;
    unsigned op=b[0]>>1;
    if(op==NAME_REQ || op==VERSION_REQ){
        if(n!=(op==NAME_REQ?2u:6u))return -EPROTO;
        return identity_reply(s,b);
    }
    unsigned ext=op==ESCAPE4;
    if(!s->masks || (ext ? (n!=12 || b[1]!=3) : (op!=FEATURES_REQ || n!=9)))return -EPROTO;
    const struct br_page_set *peer=&s->peer_caps;
    unsigned page=ext?b[2]:0,off=ext?4:1;
    if(!peer->have_maximum || (ext && b[3]!=peer->maximum) ||
       (page<3 && (!(peer->observed&(1u<<page)) || memcmp(b+off,peer->mask[page],8))) ||
       (page>peer->maximum && memcmp(b+off,(uint8_t[8]){0},8)))return -EPROTO;
    uint8_t *r=reply(s,REPLY,ext?ESCAPE4:FEATURES_RES,ext?12:9);
    if(ext){r[2]=4;r[3]=page;r[4]=2;}
    if(page<3)memcpy(r+1+off,s->masks[page],8);
    return 0;
}

enum acl_reason {
    ACL_NONE,
    ACL_ACK_INTERRUPTED,
    ACL_ACK_STALE,
    ACL_ACK_INVALID,
    ACL_ACK_TICKET,
    ACL_ACK_COUNT,
    ACL_ACK_ATTEMPTS,
    ACL_ACK_PAUSE,
    ACL_ACK_RESUME,
    ACL_ACK_PING,
    ACL_RX_INTERRUPTED,
    ACL_RX_STALE,
    ACL_RX_INVALID,
    ACL_RX_KIND,
    ACL_RX_TICKET,
    ACL_RX_COUNT,
    ACL_RX_SEQN,
    ACL_RESUME_LIMIT,
    ACL_PAUSE_DATA,
    ACL_EARLY_DATA,
    ACL_EMPTY_DATA,
    ACL_ORPHAN_TX,
    ACL_TX_FORMAT,
    ACL_TX_LIMIT,
    ACL_CONTROL_TYPE,
    ACL_PAUSE_STATE,
    ACL_PAUSE_BUSY,
    ACL_IV_SAME,
    ACL_IV_REPEAT,
    ACL_CONTROL_LENGTH,
    ACL_CONTROL_UNKNOWN,
    ACL_PING_STATE,
    ACL_QUERY_INVALID,
    ACL_DETACH,
    ACL_PING_FULL,
    ACL_PAUSE_TIMEOUT,
    ACL_AUTH_TIMEOUT,
    ACL_PING_TIMEOUT,
    ACL_TX_SUBMIT,
};

static int acl_error(struct obc_air_lmp *s,enum acl_reason reason,int error)
{
    s->trace.detail=0x80|reason;
    return error;
}

static int encrypted_control(struct obc_air_lmp *s,const struct obc_rx_packet *p)
{
    struct obc_pause *pause=&s->sc.pause;
    if(p->type!=3 || !p->length || p->length>17)return acl_error(s,ACL_CONTROL_TYPE,-EPROTO);
    struct obc_air_trace *t=&s->trace;
    t->llid=3;t->length=p->length;t->rx_op=p->data[0];
    t->rx_ext=(t->rx_op>>1)==ESCAPE4 && p->length>=2?p->data[1]:0;
    if(t->rx_op==(DETACH<<1) && p->length==2)return acl_error(s,ACL_DETACH,-ECONNRESET);
    if(pause->phase==OBC_PAUSE_STOP && p->length==1 && p->data[0]==36){
        pause->phase=OBC_PAUSE_START;
        return 0;
    }
    if(pause->phase!=OBC_PAUSE_IDLE)return acl_error(s,ACL_PAUSE_STATE,-EPROTO);
    if(p->length==17 && p->data[0]==(PAUSE_AES<<1)){
        if(!s->accepted || s->ping_due || s->ping_state!=PING_IDLE || s->pending_control ||
           pause->used>=4)return acl_error(s,ACL_PAUSE_BUSY,-EPROTO);
        for(unsigned i=0;i<8;i++)pause->next_iv[i]=p->data[8-i];
        if(!memcmp(pause->next_iv,s->sc.iv,8))return acl_error(s,ACL_IV_SAME,-EPROTO);
        for(unsigned i=0;i<pause->used;i++)
            if(!memcmp(pause->next_iv,pause->previous[i],8))return acl_error(s,ACL_IV_REPEAT,-EPROTO);
        pause->phase=OBC_PAUSE_DRAIN;
        pause->started=obc_timer_ticks();
        return 0;
    }
    if(p->length==1 && p->data[0]==(SETUP_COMPLETE<<1) && s->accepted && !s->peer){
        s->peer=1;
        return 0;
    }
    unsigned op=t->rx_op>>1;
    if(op==SET_AFH){
        if(p->length!=16 || (t->rx_op&1) || p->data[5]>1 || !obc_lmp_ready(s) ||
           !s->masks || (s->masks[0][4]&8u))return acl_error(s,ACL_CONTROL_UNKNOWN,-EPROTO);
        /* Core Vol 2 C 2.5: unsupported optional SET_AFH has no LMP response. */
        t->afh_seen_mode=1+p->data[5];
        return 0;
    }
    if(op==NAME_REQ || op==VERSION_REQ || op==FEATURES_REQ || (op==ESCAPE4 && t->rx_ext==3)){
        if(!obc_lmp_ready(s) || query_reply(s,p->data,p->length))return acl_error(s,ACL_QUERY_INVALID,-EPROTO);
        return 0;
    }
    if(p->length!=2)return acl_error(s,ACL_CONTROL_LENGTH,-EPROTO);
    if(p->data[0]==(ESCAPE4<<1) && p->data[1]==PING_REQ){
        if(s->ping_due)return acl_error(s,ACL_PING_FULL,-ENOBUFS);
        s->ping_due=1;
        return 0;
    }
    if(p->data[0]==((ESCAPE4<<1)|1) && p->data[1]==PING_RES){
        if(s->ping_state==PING_SENT)s->ping_state=PING_EARLY;
        else if(s->ping_state==PING_WAIT)s->ping_state=PING_IDLE;
        else return acl_error(s,ACL_PING_STATE,-EPROTO);
        return 0;
    }
    return acl_error(s,ACL_CONTROL_UNKNOWN,-EPROTO);
}

static int encrypted_acl(struct obc_air_lmp *s)
{
    const struct obc_sc_start *sc=&s->sc;
    uint64_t now=obc_timer_ticks();
    struct obc_pause *pause=&s->sc.pause;
    if(pause->phase && now-pause->started>=OBC_TICKS_PER_SECOND)return acl_error(s,ACL_PAUSE_TIMEOUT,-ETIMEDOUT);
    if(!s->last_authenticated)s->last_authenticated=now;
    if(now-s->last_authenticated>=OBC_TICKS_PER_SECOND)return acl_error(s,ACL_AUTH_TIMEOUT,-ETIMEDOUT);
    if(s->ping_state!=PING_IDLE && now-s->ping_submitted>=PING_INTERVAL)
        return acl_error(s,ACL_PING_TIMEOUT,-ETIMEDOUT);
    if(s->pending_id){
        struct obc_event e={0};
        enum obc_event_result status=obc_event_poll(&s->events,sc->epoch,&e);
        if(status!=OBC_EVENT_WAIT){
            if(status!=OBC_EVENT_ACK)return acl_error(s,status==OBC_EVENT_INTERRUPTED?ACL_ACK_INTERRUPTED:
                status==OBC_EVENT_STALE?ACL_ACK_STALE:ACL_ACK_INVALID,-EPROTO);
            if(e.ticket!=s->pending_id)return acl_error(s,ACL_ACK_TICKET,-EPROTO);
            if(e.count!=s->tx_count)return acl_error(s,ACL_ACK_COUNT,-EPROTO);
            if(!e.attempts)return acl_error(s,ACL_ACK_ATTEMPTS,-EPROTO);
            if(s->cancel())return -ECANCELED;
            if(!obc_air_session_live(&sc->ticket))return -ESTALE;
            s->pending_id=0;
            s->tx_count++;
            if(s->pending_control){
                if(s->pending_control==PAUSE_REPLY){
                    if(pause->phase!=OBC_PAUSE_TX)return acl_error(s,ACL_ACK_PAUSE,-EPROTO);
                    pause->phase=OBC_PAUSE_STOP;
                }else if(s->pending_control==RESUME_REPLY){
                    if(pause->phase!=OBC_RESUME_TX)return acl_error(s,ACL_ACK_RESUME,-EPROTO);
                    pause->phase=OBC_PAUSE_IDLE;
                    pause->started=0;
                }else if(s->pending_control==PING_REQ){
                    if(s->ping_state==PING_SENT)s->ping_state=PING_WAIT;
                    else if(s->ping_state==PING_EARLY)s->ping_state=PING_IDLE;
                    else return acl_error(s,ACL_ACK_PING,-EPROTO);
                }
                s->pending_control=0;
                s->lmp_acked++;
            }else s->data_acked++;
        }
    }
    if(!s->rx.size && !s->action && pause->phase!=OBC_PAUSE_TX && pause->phase!=OBC_RESUME_READY &&
       pause->phase!=OBC_RESUME_TX){
        struct obc_rx_packet p={0};
        enum obc_rx_result status=obc_rx_poll(&s->reader,sc->epoch,sc->lt,&p);
        if(status!=OBC_RX_WAIT){
            if(status!=(pause->phase==OBC_PAUSE_START?OBC_RX_START:OBC_RX_PACKET))
                return acl_error(s,status==OBC_RX_INTERRUPTED?ACL_RX_INTERRUPTED:status==OBC_RX_STALE?ACL_RX_STALE:
                                 status==OBC_RX_INVALID?ACL_RX_INVALID:ACL_RX_KIND,-EPROTO);
            if(p.ticket<=s->last_rx)return acl_error(s,ACL_RX_TICKET,-EPROTO);
            if(p.count!=s->rx_count)return acl_error(s,ACL_RX_COUNT,-EPROTO);
            if(p.seqn!=s->rx_next)return acl_error(s,ACL_RX_SEQN,-EPROTO);
            if(s->cancel())return -ECANCELED;
            if(!obc_air_session_live(&sc->ticket))return -ESTALE;
            s->last_rx=p.ticket;
            s->rx_next^=1;
            if(status==OBC_RX_START){
                if(pause->used>=4 || s->tx_count>=UINT32_MAX-pause->ticket_base)return acl_error(s,ACL_RESUME_LIMIT,-EPROTO);
                memcpy(pause->previous[pause->used++],sc->iv,8);
                memcpy(s->sc.iv,pause->next_iv,8);
                memset(pause->next_iv,0,8);
                pause->ticket_base+=(uint32_t)s->tx_count;
                s->tx_count=s->rx_count=0;
                pause->phase=OBC_RESUME_READY;
            }else{
                if(pause->phase && p.llid!=3)return acl_error(s,ACL_PAUSE_DATA,-EPROTO);
                if(p.llid==3){
                    int rc=encrypted_control(s,&p);
                    if(rc)return rc;
                }else if(p.length){
                    if(!obc_lmp_ready(s))return acl_error(s,ACL_EARLY_DATA,-EPROTO);
                    s->rx=(struct obc_air_packet){.size=p.length+1,.dh1=p.type==4,.seqn=p.seqn,
                                                 .data={(p.length<<3)|4u|p.llid}};
                    memcpy(s->rx.data+1,p.data,p.length);
                }else if(p.llid!=1)return acl_error(s,ACL_EMPTY_DATA,-EPROTO);
                s->last_authenticated=now;
                s->rx_count++;
            }
        }
    }
    if(s->pending_id)return 0;
    if(pause->phase==OBC_PAUSE_STOP || pause->phase==OBC_PAUSE_START)return 0;
    if(pause->phase==OBC_PAUSE_TX || pause->phase==OBC_RESUME_TX)return acl_error(s,ACL_ORPHAN_TX,-EPROTO);
    unsigned control=pause->phase==OBC_RESUME_READY?RESUME_REPLY:
                     pause->phase==OBC_PAUSE_DRAIN?PAUSE_REPLY:s->ping_due?PING_RES:s->action;
    if(!control && s->ping_state==PING_IDLE && now-s->last_authenticated>=PING_INTERVAL)
        control=PING_REQ;
    if(!control && !s->tx.size)return 0;
    uint8_t command[2]={(ESCAPE4<<1)|(control==PING_REQ),control};
    if(control==RESUME_REPLY)command[0]=ACCEPTED<<1;
    unsigned n=control?2:s->tx.size-1u,llid=control?3:s->tx.data[0]&3u;
    if(control==REPLY)n=s->response.size-1u;
    if(!control && (!obc_lmp_ready(s) || !n || n!=(s->tx.data[0]>>3) || llid<1 || llid>2 ||
       s->tx.dh1>1))return acl_error(s,ACL_TX_FORMAT,-EPROTO);
    if(s->tx_count>=UINT32_MAX-pause->ticket_base)return acl_error(s,ACL_TX_LIMIT,-EPROTO);
    if(s->cancel())return -ECANCELED;
    if(!obc_air_session_live(&sc->ticket))return -ESTALE;
    uint32_t id=pause->ticket_base+(uint32_t)s->tx_count+1;
    unsigned type=!control && s->tx.dh1?4:3;
    const uint8_t *data=control==REPLY?s->response.data+1:control?command:s->tx.data+1;
    enum obc_tx_result result=obc_tx_submit(sc->epoch,id,sc->lt,type,llid,data,n);
    if(result==OBC_TX_BUSY)return 0;
    if(result!=OBC_TX_QUEUED)return acl_error(s,ACL_TX_SUBMIT,-EIO);
    s->pending_id=id;
    s->pending_control=control;
    if(control){
        s->trace.tx_op=data[0];
        s->trace.tx_ext=(data[0]>>1)==ESCAPE4?data[1]:0;
    }
    if(control==PING_REQ){s->ping_state=PING_SENT;s->ping_submitted=now;}
    else if(control==REPLY){s->action=0;s->response.size=0;}
    else if(control==PING_RES)s->ping_due=0;
    else if(control==RESUME_REPLY)pause->phase=OBC_RESUME_TX;
    else if(control==PAUSE_REPLY)pause->phase=OBC_PAUSE_TX;
    else s->tx=(struct obc_air_packet){0};
    return 0;
}

static int ccm_session(struct obc_air_lmp *s,enum obc_trace_site site)
{
    const struct obc_sc_start *sc=&s->sc;
    struct obc_session_diag *diag=&s->trace.session;
    if(sc->task!=s->queue.task)diag->cause=SESSION_TASK;
    else if(sc->epoch!=s->queue.epoch)diag->cause=SESSION_EPOCH;
    else if(sc->ticket.epoch!=sc->epoch)diag->cause=SESSION_TICKET;
    else if(s->encrypted)return obc_air_session_live(&sc->ticket);
    else if(obc_air_session_check(&sc->ticket,diag))return 1;
    if(!s->encrypted){
        if(diag->cause<=SESSION_HALTED){
            uint8_t cause=diag->cause;
            memset(diag,0xff,sizeof *diag);
            diag->cause=cause;
        }
        diag->words=site==AIR_CCM_POST_ACK ? 4 : s->events.next<4 ? s->events.next : UINT8_MAX;
        s->trace.where=site;
    }
    return 0;
}

static int encrypted_step(struct obc_air_lmp *s)
{
    s->trace.where=AIR_CCM;
    const struct obc_sc_start *sc=&s->sc;
    if(!s->cancel || s->cancel())return -ECANCELED;
    if(!ccm_session(s,AIR_CCM_PRE_ACK))return -ESTALE;
    if(s->encrypted)return encrypted_acl(s);
    if(obc_timer_ticks()>=sc->deadline)return -ETIMEDOUT;
    struct obc_event e={0};
    enum obc_event_result result=obc_event_poll(&s->events,sc->epoch,&e);
    if(result==OBC_EVENT_WAIT)return 0;
    if(result!=OBC_EVENT_ACK || e.ticket!=1 || e.count!=0 || !e.attempts)return -EPROTO;
    if(s->cancel())return -ECANCELED;
    if(!ccm_session(s,AIR_CCM_POST_ACK))return -ESTALE;
    if(obc_timer_ticks()>=sc->deadline)return -ETIMEDOUT;
    s->first_attempts=e.attempts;
    s->lmp_acked++;
    s->tx_count=1;
    s->last_authenticated=obc_timer_ticks();
    s->trace.llid=s->trace.length=s->trace.rx_op=s->trace.rx_ext=0;
    s->trace.tx_op=s->trace.tx_ext=0;
    s->encrypted=1;
    return 0;
}

static int prompt_valid(const struct obc_air_lmp *s,uint64_t now)
{
    const struct br_delivery *d=s->pair;
    return d && !s->failed && s->accepted && d->phase==BR_SSP && d->route.task==s->queue.task &&
        d->route.link==s->queue.epoch && d->route.attempt && d->route.attempt==d->ssp.epoch &&
        d->ssp.attempt.state==BA_PROMPT && now<d->deadline;
}

int obc_lmp_prompt(struct obc_air_lmp *s,uint8_t number[4])
{
    if(!s->pair || s->prompt_attempt || s->pair->ssp.attempt.state!=BA_PROMPT)return 0;
    uint64_t now=obc_timer_ticks();
    if(!prompt_valid(s,now))return -ESTALE;
    char digits[7];
    uint32_t attempt=s->pair->route.attempt,value=0;
    int rc=br_attempt_display(&s->pair->ssp.attempt,attempt,now,digits);
    if(!rc){
        for(unsigned i=0;i<6;i++)value=value*10+(digits[i]-'0');
        for(unsigned i=0;i<4;i++)number[i]=(uint8_t)(value>>(8*i));
        s->prompt_attempt=attempt;
    }
    mbedtls_platform_zeroize(digits,sizeof digits);
    mbedtls_platform_zeroize(&value,sizeof value);
    return rc ? -EPROTO : 1;
}

int obc_lmp_confirm(struct obc_air_lmp *s,unsigned agree)
{
    uint64_t now=obc_timer_ticks();
    if(agree>1 || !prompt_valid(s,now) || s->prompt_attempt!=s->pair->route.attempt)return -ESTALE;
    uint32_t attempt=s->prompt_attempt;
    s->prompt_attempt=0;
    return br_ssp_lmp_decide(&s->pair->ssp,attempt,agree,now) ? -EPROTO : 0;
}

static struct obc_air_lmp *pair_link;

static int pair_submit(uint32_t task,uint32_t link,unsigned dh1,const uint8_t *body,unsigned n,uint32_t *ticket)
{
    struct obc_air_acl *q=pair_link ? &pair_link->queue : NULL;
    if(!q || task!=q->task || link!=q->epoch || dh1 || !body || !ticket || n<2 || n>18 ||
       (body[0]&3u)!=3 || (body[0]>>3)!=n-1 || q->tx_pending)return -EPROTO;
    struct obc_air_packet p={.size=n};
    memcpy(p.data,body,n);
    int rc=trace_submit(pair_link,&p);
    if(!rc)return -EAGAIN;
    if(rc!=1 || !q->tx_pending)return -EIO;
    *ticket=q->tx_pending;
    return 0;
}

static int pair_ack(uint32_t task,uint32_t link,uint32_t ticket)
{
    struct obc_air_acl *q=pair_link ? &pair_link->queue : NULL;
    if(!q || task!=q->task || link!=q->epoch || !ticket || q->tx_pending!=ticket)return -ESTALE;
    return trace_ack(pair_link);
}

static int pair_service(struct obc_air_lmp *s)
{
    s->trace.where=AIR_PAIR_SERVICE;
    if(pair_link)return -EBUSY;
    pair_link=s;
    int rc=br_delivery_service(s->pair,s->pair->route,obc_timer_ticks(),pair_submit,pair_ack);
    pair_link=NULL;
    s->trace.where=AIR_PAIR_SERVICE;
    if(rc==BR_DELIVERED)s->lmp_acked++;
    return rc;
}

static int challenge(void *source,uint8_t *out,size_t n)
{
    uint8_t material[48];
    if(!source || !out || n!=16)return -1;
    int ok=br_ram_read(source,material,sizeof material)==48;
    if(ok)memcpy(out,material,n);
    mbedtls_platform_zeroize(material,sizeof material);
    return ok ? 16 : -1;
}

static void verified(void *ctx,uint32_t attempt,const uint8_t key[16],const uint8_t aes[16],const uint8_t iv[8])
{
    struct obc_air_lmp *s=ctx;
    obc_sc_authenticated(&s->sc,attempt,key,aes,iv);
    if(s->sc.phase && s->binding==OBC_BIND){
        memcpy(s->link_key,key,16);
        s->key_valid=1;
    }
}

static int authenticated(struct obc_air_lmp *s)
{
    struct br_delivery *d=s->pair;
    struct br_route r=d->route;
    if(s->signal.used || s->queue.tx_pending || d->tx.len || s->sc.task || s->sc.ticket.epoch ||
       !s->lt || s->lt>7 || s->cancel())return -ESTALE;
    s->sc=(struct obc_sc_start){.task=r.task,.epoch=r.link,.attempt=r.attempt,
                                .lt=s->lt,.deadline=d->deadline};
    if(br_post_finish(&d->post,r,obc_timer_ticks(),verified,s) ||
       !s->sc.phase || s->sc.attempt!=r.attempt || br_delivery_cancel(d,r)!=BR_IDLE)return -EPROTO;
    s->pair=NULL;
    br_ram_close(s->seed);
    s->seed=NULL;
    return 0;
}

static int waiting_for_peer(const struct br_delivery *d)
{
    return (d->phase==BR_IO && d->io.phase==IO_WAIT_REQ) ||
           (d->phase==BR_AUTH && d->post.auth.epoch && !d->post.auth.step);
}

static int waiting_reply(struct obc_air_lmp *s)
{
    s->trace.where=AIR_WAIT_REPLY;
    struct br_delivery *d=s->pair;
    if(!waiting_for_peer(d) || d->tx.len || d->io.tx.len)return -EPROTO;
    if(s->flight){
        if(s->action || s->flight!=REPLY || !s->reply_ticket || s->queue.tx_pending!=s->reply_ticket)
            return -ESTALE;
        int rc=trace_ack(s);
        if(rc<=0)return rc;
        if(rc!=1 || s->queue.tx_pending)return -ESTALE;
        s->reply_ticket=0;
        s->flight=0;
        s->lmp_acked++;
        return 0;
    }
    if(s->action!=REPLY || !s->response.size || s->queue.tx_pending || s->reply_ticket)return -ESTALE;
    int rc=trace_submit(s,&s->response);
    if(rc<=0)return rc;
    if(rc!=1 || !s->queue.tx_pending)return -ESTALE;
    s->reply_ticket=s->queue.tx_pending;
    s->flight=REPLY;
    s->action=0;
    s->response.size=0;
    return 0;
}

static int waiting_request(struct obc_air_lmp *s,const struct obc_air_packet *p)
{
    s->trace.where=AIR_WAIT_REQUEST;
    struct br_delivery *d=s->pair;
    const uint8_t *b=p->data;
    uint32_t ticket=s->queue.rx_last;
    if(!ticket || (d->last_rx && (ticket==d->last_rx || ticket-d->last_rx>UINT32_MAX/2)))
        return -ESTALE;
    if(p->dh1 || (b[0]&3u)!=3 || (b[1]&1u) || p->size!=(b[0]>>3)+1)return -EPROTO;
    if(query_reply(s,b+1,p->size-1))return -EPROTO;
    d->last_rx=ticket;
    return waiting_reply(s);
}

static unsigned signal_word(const uint8_t *p)
{
    return p[0]|((unsigned)p[1]<<8);
}

static int signal_service(struct obc_air_lmp *s)
{
    struct obc_pair_signal *q=&s->signal;
    s->trace.where=AIR_ACK;
    if(q->ticket){
        if(q->ticket!=s->queue.tx_pending)return -ESTALE;
        int rc=trace_ack(s);
        if(rc<=0)return rc;
        if(rc!=1 || s->queue.tx_pending)return -ESTALE;
        q->ticket=0;
        s->trace.signal_acked=1;
        q->cursor+=4+q->bytes[q->cursor+2];
    }
    while(q->cursor<q->used){
        unsigned code=q->bytes[q->cursor];
        if(code>11 || !(code&1u))break;
        s->trace.signal_state=SIGNAL_IGNORED;
        s->trace.signal_code=code;
        s->trace.signal_value=q->bytes[q->cursor+2];
        s->trace.signal_acked=0;
        q->cursor+=4+q->bytes[q->cursor+2];
    }
    if(q->cursor==q->used){
        *q=(struct obc_pair_signal){0};
        return 0;
    }
    if(s->queue.tx_pending || s->pair->tx.len || s->sc.task || s->encrypted)return -ESTALE;
    const uint8_t *cmd=q->bytes+q->cursor;
    struct obc_air_packet reply={0};
    uint8_t *b=reply.data+1;
    b[2]=1;
    b[5]=cmd[1];
    s->trace.signal_code=cmd[0];
    s->trace.signal_state=0;
    s->trace.signal_value=cmd[2];
    s->trace.signal_acked=0;
    switch(cmd[0]){
    case 10:
        b[4]=11;b[8]=cmd[4];b[9]=cmd[5];
        if(signal_word(cmd+4)==2)b[6]=8;
        else{b[6]=4;b[10]=1;}
        break;
    case 8:
        b[4]=9;
        break;
    case 2:
        b[4]=3;b[6]=8;b[10]=cmd[6];b[11]=cmd[7];
        b[12]=signal_word(cmd+6)<64?6:3;
        break;
    default:
        b[4]=1;b[6]=2;
    }
    b[0]=4+b[6];
    reply.size=5+b[0];
    reply.data[0]=((reply.size-1)<<3)|6u;
    int rc=trace_submit(s,&reply);
    if(rc<=0)return rc;
    if(rc!=1 || !s->queue.tx_pending)return -ESTALE;
    q->ticket=s->queue.tx_pending;
    return 0;
}

static int signal_receive(struct obc_air_lmp *s,const struct obc_air_packet *p)
{
    struct obc_pair_signal *q=&s->signal;
    struct br_delivery *d=s->pair;
    uint32_t ticket=s->queue.rx_last;
    struct obc_air_trace *t=&s->trace;
    t->signal_state=t->signal_code=t->signal_acked=0;
    if(!s->local || !s->peer || s->sc.task || s->encrypted || q->cursor ||
       (p->data[0]&3u)!=(q->used?1u:2u) || p->size<2 || p->size>sizeof p->data ||
       (p->data[0]>>3)!=p->size-1 || q->used+p->size-1u>sizeof q->bytes)return -EPROTO;
    if(!ticket || (d->last_rx && (ticket==d->last_rx || ticket-d->last_rx>UINT32_MAX/2)))return -ESTALE;
    d->last_rx=ticket;
    memcpy(q->bytes+q->used,p->data+1,p->size-1);
    q->used+=p->size-1;
    if(q->used<4)return 0;
    unsigned total=4+signal_word(q->bytes);
    if(total<8 || total>sizeof q->bytes || q->used>total)return -EPROTO;
    if(signal_word(q->bytes+2)!=1){
        t->signal_state=SIGNAL_CID_REJECT;
        t->signal_value=signal_word(q->bytes+2);
        return -EPROTO;
    }
    if(q->used<total)return 0;
    for(unsigned pos=4;pos<total;){
        const uint8_t *cmd=q->bytes+pos;
        if(total-pos<4){
            t->signal_state=SIGNAL_CID_REJECT;
            t->signal_value=1;
            return -EPROTO;
        }
        unsigned n=signal_word(cmd+2);
        if(!cmd[0] || !cmd[1] || n>total-pos-4 || (cmd[0]==10 && n!=2) || (cmd[0]==2 && n!=4)){
            t->signal_state=SIGNAL_BAD_COMMAND;
            t->signal_code=cmd[0];
            t->signal_value=n;
            return -EPROTO;
        }
        pos+=4+n;
    }
    q->cursor=4;
    return signal_service(s);
}

static int pair_step(struct obc_air_lmp *s)
{
    trace_phase(s);
    struct br_delivery *d=s->pair;
    if(!s->accepted || !s->cancel || s->tx.size || s->rx.size)return -EPROTO;
    if(s->cancel())return -ECANCELED;
    if(s->signal.cursor)return signal_service(s);
    if(s->flight || s->action || s->reply_ticket)return waiting_reply(s);
    int rc=pair_service(s);
    if(rc<0)return -EIO;
    if(rc==BR_WAIT)return 0;
    if(rc==BR_IDLE){
        struct obc_air_packet p;
        rc=trace_receive(s,&p);
        if(rc<0)return rc;
        if(rc){
            if((p.data[0]&3u)!=3)return signal_receive(s,&p);
            if(p.size>=2 && (p.data[1]>>1)==SETUP_COMPLETE)
                return peer_setup(s,&p);
            if(waiting_for_peer(d) && p.size>=2){
                unsigned op=p.data[1]>>1;
                if(op==NAME_REQ || op==VERSION_REQ || op==FEATURES_REQ ||
                   (op==ESCAPE4 && p.size>=3 && p.data[2]==3))return waiting_request(s,&p);
            }
            s->trace.where=AIR_PAIR_INPUT;
            rc=br_delivery_receive(d,d->route,s->queue.rx_last,p.dh1,p.data,p.size,obc_timer_ticks());
            if(rc==BR_WAIT || rc==BR_DUPLICATE)return -ESTALE;
            if(rc<0 && !d->io.tx.len && !d->ssp.failure && !d->ssp.attempt.key.tx.len)return -EPROTO;
        }
    }
    if(d->phase==BR_IO){
        if(d->io.phase==IO_DENIED)return -ECONNREFUSED;
        if(d->io.phase==IO_READY){
            s->trace.where=AIR_IO_START;
            trace_phase(s);
            uint64_t now=obc_timer_ticks();
            if(!s->seed || !s->seed->remaining || d->io.role!=BR_LINK_PERIPHERAL ||
               br_post_open(&d->post,d->route,d->io.role,d->io.local.address,d->io.peer.address,now,d->deadline) ||
               br_delivery_start_seeded(d,d->route,now,br_ram_read,s->seed,br_post_collect,&d->post))return -EIO;
        }
    }
    if(s->cancel())return -ECANCELED;
    if(d->phase==BR_SSP){
        s->trace.where=AIR_AUTH;
        if(d->ssp.attempt.state==BA_DERIVED){
            if(!s->seed || br_delivery_auth(d,d->route,obc_timer_ticks(),challenge,s->seed))return -EIO;
        }else if(!d->ssp.attempt.epoch && !d->ssp.failure){
            return d->ssp.attempt.state==BA_REFUSED ? -ECONNREFUSED : -EPROTO;
        }
    }
    if(d->phase==BR_AUTH && br_sc_ready(&d->post.auth,d->route.attempt)){
        s->trace.where=AIR_AUTH;
        return authenticated(s);
    }
    return pair_service(s)<0 ? -EPROTO : 0;
}

static int step(struct obc_air_lmp *s)
{
    if(s->sc.ticket.epoch)return encrypted_step(s);
    if(s->sc.task && (obc_timer_ticks()>=s->sc.deadline || !s->cancel || s->cancel()))return -ECANCELED;
    if(s->pair && (s->pair->route.task!=s->queue.task || s->pair->route.link!=s->queue.epoch ||
       !s->pair->route.attempt || obc_timer_ticks()>=s->pair->deadline))return -ESTALE;
    if(s->pair && s->pair->phase!=BR_PAGES)return pair_step(s);
    int rc=trace_ack(s);
    if (rc<0) return rc;
    if (rc) {
        unsigned done=s->flight;
        s->flight=0;
        if (done==DATA) s->data_acked++;
        else s->lmp_acked++;
        if(done==PAGE){
            struct br_delivery *d=s->pair;
            if(!d || !d->tx.len || br_pages_record(&d->pages,d->route.attempt,BR_PAGE_TX,
               d->tx.data,d->tx.len))return -EPROTO;
            d->tx=(struct br_pending_dm1){0};
        }
        if(done==MODE_REPLY || done==SIZE_REPLY){
            s->trace.where=AIR_SC;
            rc=obc_sc_acked(&s->sc,s->queue.task,s->queue.epoch,done==MODE_REPLY?15:16);
            if(rc)return rc;
        }
        if (done==REJECT) return -ECONNREFUSED;
        if (done==ACCEPT) {
            s->accepted=1;
            reply(s,SETUP,SETUP_COMPLETE,1)[1]|=1;
        }
        if (done==SETUP) s->local=1;
    }
    if(s->flight==PAGE || s->flight==MODE_REPLY || s->flight==SIZE_REPLY ||
       (s->pair && s->flight==SETUP))return 0;
    if(s->pair && s->accepted && !s->flight && !s->action && !s->waiting &&
       s->pair->pages.seen==7 && !s->pair->pages.pending[0] && !s->pair->pages.pending[1]){
        rc=feature_step(s);
        if(rc)return rc;
        return pair_step(s);
    }
    if (!s->waiting && !s->action && !s->rx.size && s->flight!=ACCEPT && s->flight!=REJECT) {
        struct obc_air_packet p;
        rc=trace_receive(s,&p);
        if (rc<0) return rc;
        if (rc && (rc=process(s,&p))<0) return rc;
    }
    if (s->flight) return 0;
    if(s->pair && s->pair->phase==BR_PAGES && !s->waiting && !s->action){
        rc=feature_step(s);
        if(rc)return rc;
    }
    if (!s->action && (!s->tx.size || !obc_lmp_ready(s))) return 0;
    if (!s->action && (s->tx.data[0]&3u)==3) return -EINVAL;
    struct obc_air_packet *p=s->action?&s->response:&s->tx;
    rc=trace_submit(s,p);
    if (rc<0) return rc;
    if (rc) {
        s->flight=s->action?s->action:DATA;
        s->action=0;
        p->size=0;
    }
    return 0;
}

int obc_lmp_step(struct obc_air_lmp *s)
{
    if(s->failed)return -EPROTO;
    trace_phase(s);
    s->trace.where=AIR_ROUTE;
    int rc=step(s);
    if(rc<0){
        obc_air_fault(&s->trace,s->trace.where,rc);
        mbedtls_platform_zeroize(s->link_key,16);
        s->key_valid=0;
        s->failed=1;
        obc_lmp_trace_state(s);
        if(s->pair)br_delivery_cancel(s->pair,s->pair->route);
        br_ram_close(s->seed);
        s->seed=NULL;
        s->pair=NULL;
        s->prompt_attempt=0;
        if(s->sc.ticket.epoch)rc=obc_air_abort(rc);
        obc_rx_reset(&s->reader);
        s->rx=(struct obc_air_packet){0};
        s->tx=(struct obc_air_packet){0};
        s->encrypted=0;
        obc_event_reset(&s->events);
        obc_sc_clear(&s->sc);
    }
    return rc;
}
