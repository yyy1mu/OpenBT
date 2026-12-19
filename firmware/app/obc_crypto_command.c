#include "obc_tx.h"
#include "obc_mode_request.h"
#include "obc_crypto_command.h"
#include "obc_platform.h"
#define FIRST_FAULT 0x43c2017cu
#define PROBE 0x43c2002cu
#define GENERATION 0x43c20110u
#define MODE_STATE 0x43c20178u
#define CONFIG_STATUS 0x43c20100u
#define EVENT_STATUS 0x43c200c0u
#define COMMAND 0x43c20160u
#define STATUS 0x43c20170u
#define LIMIT 16384u
static struct obc_reply terminal;

static void issue(uintptr_t addr,uint32_t value)
{
    obc_write32(addr,value);
#if defined(__arm__)
    __asm__ volatile("dsb sy" ::: "memory");
#endif
}

static struct obc_reply stop(enum obc_rc rc)
{
    obc_diag_finish(rc==CMD_TIMEOUT ? -ETIMEDOUT : -EPROTO);
    terminal.rc=CMD_HALTED;
    terminal.halt_requested=1;
    issue(PROBE,1);
    for(unsigned i=0;i<LIMIT;i++){
        uint32_t probe=obc_read32(PROBE);
        if(probe<64 && (probe&0x24u)==0x20u){
            terminal.stopped=1;
            break;
        }
    }
    struct obc_reply result=terminal;
    result.rc=rc;
    return result;
}

static int accepts(enum obc_op op,uint32_t s)
{
    switch(op){
    case OBC_PAUSE:return s==14 || s==30;
    case OBC_RESUME:return s==6;
    case OBC_RETIRE:return (s & ~0xc0u)==0x26u;
    case OBC_QUERY:return s==6 || s==14 || s==30;
    default:return 0;
    }
}

static int live(uint32_t probe){return probe==4;}

struct obc_reply obc_command(const struct obc_config_ticket *ticket,enum obc_op op,
                             uint32_t ticks,const volatile uint32_t *cancel)
{
    if(terminal.halt_requested)return terminal;
    if(!ticket || !ticket->epoch || ticket->generation>>31 || (unsigned)op>OBC_QUERY || !ticks)
        return (struct obc_reply){.rc=CMD_INVALID};
    if(cancel && *cancel)return (struct obc_reply){.rc=CMD_CANCELLED};
    uint64_t start=obc_timer_ticks();
    uint32_t gen=ticket->generation;
    if(obc_read32(GENERATION)!=gen || !live(obc_read32(PROBE)))
        return (struct obc_reply){.rc=CMD_INTERRUPTED};
    uint32_t old=obc_read32(STATUS);
    if(old==1)return (struct obc_reply){.rc=CMD_BUSY};
    if(old && old!=2 && !accepts(OBC_QUERY,old) && !accepts(OBC_RETIRE,old))
        return stop(CMD_PROTOCOL);
    if(obc_read32(GENERATION)!=gen)return (struct obc_reply){.rc=CMD_INTERRUPTED};
    if(cancel && *cancel)return (struct obc_reply){.rc=CMD_CANCELLED};
    if(obc_timer_ticks()-start>=ticks)return (struct obc_reply){.rc=CMD_TIMEOUT};
    issue(COMMAND+4u*op,ticket->epoch);
    for(unsigned i=0;i<LIMIT;i++){
        uint32_t s=obc_read32(STATUS);
        if(obc_start_diag.stage==SC_QUERY && !obc_start_diag.closed){
            obc_start_diag.polls[WAIT_QUERY]=i+1;
            obc_start_diag.query=(uint8_t)s;
        }
        uint32_t probe=obc_read32(PROBE);
        if(obc_read32(GENERATION)!=gen || !s)return stop(CMD_INTERRUPTED);
        if(cancel && *cancel)return stop(CMD_CANCELLED);
        if(obc_timer_ticks()-start>=ticks)return stop(CMD_TIMEOUT);
        if(!live(probe) && !(op==OBC_RETIRE && (probe==0 || probe==8)))
            return stop(CMD_INTERRUPTED);
        if(s==1)continue;
        if(s==2)return (struct obc_reply){.rc=CMD_REJECTED};
        if(!accepts(op,s))return stop(CMD_PROTOCOL);
        return (struct obc_reply){CMD_OK,(s>>3)&1,(s>>4)&1,(s>>5)&1,(s>>7)&1,(s>>6)&1,0,0};
    }
    return stop(CMD_TIMEOUT);
}

static int fail_enable(int error)
{
    obc_diag_finish(error);
    if(!terminal.halt_requested)stop(CMD_HALTED);
    return terminal.stopped ? error : -EIO;
}

static uint8_t sample_byte(uint32_t value)
{
    return value>UINT8_MAX ? UINT8_MAX : (uint8_t)value;
}

int obc_air_session_check(const struct obc_config_ticket *ticket,struct obc_session_diag *diag)
{
    if(terminal.halt_requested){
        if(diag)diag->cause=SESSION_HALTED;
        return 0;
    }
    enum obc_config_result cfg=obc_config_poll(ticket);
    uint32_t probe=0,mode=0,gen=0;
    enum obc_session_fault cause;
    if(cfg!=CFG_HANDED)cause=SESSION_CONFIG;
    else if(!live(probe=obc_read32(PROBE)))cause=SESSION_PROBE;
    else if((mode=obc_read32(MODE_STATE))!=0x43u)cause=SESSION_MODE;
    else if((gen=obc_read32(GENERATION))!=ticket->generation)cause=SESSION_GENERATION;
    else return 1;
    if(diag){
        if(cause==SESSION_CONFIG)probe=obc_read32(PROBE);
        if(cause==SESSION_CONFIG || cause==SESSION_PROBE)mode=obc_read32(MODE_STATE);
        if(cause!=SESSION_GENERATION)gen=obc_read32(GENERATION);
        diag->cause=cause;
        diag->cfg=cfg;
        diag->probe=sample_byte(probe);
        diag->mode=sample_byte(mode);
        diag->generation=ticket ? ((gen>>31)<<1) | ((gen&0x7fffffffu)!=ticket->generation) : UINT8_MAX;
        diag->config_status=sample_byte(obc_read32(CONFIG_STATUS));
        diag->event_status=sample_byte(obc_read32(EVENT_STATUS));
        diag->first_fault=obc_read32(FIRST_FAULT);
    }
    return 0;
}

int obc_air_session_live(const struct obc_config_ticket *ticket)
{
    return obc_air_session_check(ticket,0);
}

int obc_air_abort(int error)
{
    return fail_enable(error<0 ? error : -EIO);
}

int obc_air_enable(const struct obc_config_ticket *ticket,uint32_t ticks,int (*cancel)(void))
{
    if(terminal.halt_requested)return -EIO;
    if(!ticket || !ticket->epoch || !ticks)return fail_enable(-EINVAL);
    uint64_t start=obc_timer_ticks();
    for(unsigned i=0;i<LIMIT;i++){
        if(cancel && cancel())return fail_enable(-ECANCELED);
        uint64_t elapsed=obc_timer_ticks()-start;
        if(elapsed>=ticks)return fail_enable(-ETIMEDOUT);
        enum obc_config_result cfg=obc_config_poll(ticket);
        uint32_t state=obc_read32(PROBE);
        if(obc_start_diag.stage==SC_HANDOFF && !obc_start_diag.closed){
            obc_start_diag.polls[WAIT_HANDOFF]=i+1;
            obc_start_diag.cfg=(uint8_t)cfg;
            obc_start_diag.probe=(uint8_t)state;
        }
        if((cfg!=CFG_SUBMITTED && cfg!=CFG_HANDED) || (state!=0 && state!=8 && !live(state)))
            return fail_enable(-EPROTO);
        if(cfg!=CFG_HANDED || !live(state))continue;
        if(obc_read32(0x43c20178u)!=0x33u)return fail_enable(-EPROTO);
        obc_diag_stage(SC_QUERY);
        struct obc_reply reply=obc_command(ticket,OBC_QUERY,ticks-(uint32_t)elapsed,0);
        if(reply.rc!=CMD_OK || reply.held)return fail_enable(reply.rc==CMD_TIMEOUT ? -ETIMEDOUT : -EPROTO);
        elapsed=obc_timer_ticks()-start;
        if(elapsed>=ticks)return fail_enable(-ETIMEDOUT);
        obc_diag_stage(SC_MODE);
        int rc=obc_mode_request(OBC_BR_ENCRYPTED,ticks-(uint32_t)elapsed,cancel);
        if(rc)return fail_enable(rc);
        obc_diag_stage(SC_VERIFY);
        if(obc_config_poll(ticket)!=CFG_HANDED || !live(obc_read32(PROBE)) ||
           obc_read32(0x43c20178u)!=0x43u || obc_read32(GENERATION)!=ticket->generation)
            return fail_enable(-EIO);
        if(obc_timer_ticks()-start>=ticks)return fail_enable(-ETIMEDOUT);
        return 0;
    }
    return fail_enable(-ETIMEDOUT);
}

int obc_start_accept(struct obc_config_ticket *ticket,uint32_t epoch,uint32_t id,
                     unsigned lt,unsigned tx_next,unsigned rx_next,const uint8_t key[16],
                     const uint8_t iv[8],uint32_t ticks,int (*cancel)(void))
{
    static const uint8_t accepted[]={3u<<1,17};
    struct obc_config_ticket pending={0};
    if(!ticket)return fail_enable(-EINVAL);
    *ticket=pending;
    if(terminal.halt_requested)return -EIO;
    if(!lt || lt>7 || !ticks || !id)return fail_enable(-EINVAL);
    uint64_t start=obc_timer_ticks();
    if(cancel && cancel())return fail_enable(-ECANCELED);
    uint32_t probe=obc_read32(PROBE);
    if(obc_read32(0x43c20178u)!=0x33u || (probe!=0 && probe!=8))return fail_enable(-EPROTO);
    if(obc_config_seeded(&pending,epoch,1,tx_next,rx_next,key,iv)!=CFG_SUBMITTED)
        return fail_enable(-EPROTO);
    uint64_t elapsed=obc_timer_ticks()-start;
    if(elapsed>=ticks)return fail_enable(-ETIMEDOUT);
    obc_diag_stage(SC_HANDOFF);
    int rc=obc_air_enable(&pending,ticks-(uint32_t)elapsed,cancel);
    if(rc)return rc;
    if(cancel && cancel())return fail_enable(-ECANCELED);
    if(obc_timer_ticks()-start>=ticks)return fail_enable(-ETIMEDOUT);
    obc_diag_stage(SC_ENQUEUE);
    enum obc_tx_result state=obc_tx_start_state();
    if(state==OBC_TX_BLOCKED){
        if(id!=1 || !obc_air_session_live(&pending))return fail_enable(-ESTALE);
        if(cancel && cancel())return fail_enable(-ECANCELED);
        if(obc_timer_ticks()-start>=ticks)return fail_enable(-ETIMEDOUT);
        if(obc_tx_rearm(pending.generation)!=OBC_TX_READY)return fail_enable(-EIO);
        if(obc_start_diag.stage==SC_ENQUEUE && !obc_start_diag.closed)obc_start_diag.tx_rearmed=1;
        if(!obc_air_session_live(&pending))return fail_enable(-ESTALE);
        if(cancel && cancel())return fail_enable(-ECANCELED);
        if(obc_timer_ticks()-start>=ticks)return fail_enable(-ETIMEDOUT);
    }else if(state!=OBC_TX_READY)return fail_enable(-EIO);
    if(obc_tx_submit(epoch,id,lt,3,3,accepted,sizeof accepted)!=OBC_TX_QUEUED)
        return fail_enable(-EIO);
    if(cancel && cancel())return fail_enable(-ECANCELED);
    if(obc_config_poll(&pending)!=CFG_HANDED || !live(obc_read32(PROBE)) ||
       obc_read32(0x43c20178u)!=0x43u)return fail_enable(-ESTALE);
    if(obc_timer_ticks()-start>=ticks)return fail_enable(-ETIMEDOUT);
    *ticket=pending;
    return 0;
}
