#ifndef OBC_AIR_LMP_H
#define OBC_AIR_LMP_H
#include "obc_air_acl.h"
#include "br_pages.h"
#include "obc_sc_start.h"
#include "obc_event.h"
#include "obc_rx.h"
enum obc_trace_site {
    AIR_WINDOW, AIR_PAGE, AIR_TASK, AIR_UART, AIR_HOST, AIR_CANCEL, AIR_ROUTE, AIR_ACK,
    AIR_RX, AIR_PDU, AIR_FEATURE, AIR_SUBMIT, AIR_PAIR_SERVICE, AIR_PAIR_INPUT,
    AIR_IO_START, AIR_AUTH, AIR_SC, AIR_CCM, AIR_PROMPT, AIR_CONFIRM, AIR_EMIT,
    AIR_HOST_STATE, AIR_WAIT_REPLY, AIR_WAIT_REQUEST, AIR_PAIR_SETUP,
    AIR_CCM_PRE_ACK, AIR_CCM_POST_ACK
};
enum obc_signal_trace { SIGNAL_CID_REJECT=0x40, SIGNAL_BAD_COMMAND, SIGNAL_IGNORED };
struct obc_air_trace {
    uint64_t accepted_at,ended;
    int32_t error;
    uint16_t packets;
    uint8_t host_accept,site,where,phase,detail,progress;
    uint8_t llid,length,rx_op,rx_ext,tx_op,tx_ext;
    uint8_t rx_meta,first_empty;
    uint16_t signal_value;
    uint8_t signal_state,signal_code,signal_acked;
    uint8_t acl_state,acl_pending,afh_seen_mode;
    struct obc_session_diag session;
};
static inline void obc_air_fault(struct obc_air_trace *t,unsigned site,int error)
{
    if(!t->error && error<0){t->error=error;t->site=site;}
}
struct obc_pair_signal {
    uint32_t ticket;
    uint8_t bytes[4+48],used,cursor;
};
struct obc_air_lmp {
    struct obc_pair_signal signal;
    uint8_t binding,key_valid,link_key[16];
    struct obc_air_trace trace;
    struct obc_air_acl queue;
    struct br_delivery *pair;
    struct br_ram_seed *seed;
    const uint8_t (*masks)[8];
    struct obc_sc_start sc;
    int (*cancel)(void);
    struct obc_event_reader events;
    struct obc_rx_reader reader;
    uint64_t tx_count,rx_count;
    uint64_t last_authenticated,ping_submitted;
    uint8_t ping_state,ping_due,pending_control;
    struct br_page_set peer_caps;
    uint32_t reply_ticket;
    uint32_t prompt_attempt;
    uint32_t pending_id,last_rx,first_attempts;
    uint8_t rx_next,lt;
    uint8_t failed,encrypted;
    struct obc_air_packet rx,tx,response;
    uint32_t data_acked,lmp_acked;
    uint8_t waiting,accepted,peer,local,action,flight,features,version,extended;
};
int obc_lmp_prompt(struct obc_air_lmp *,uint8_t [4]);
int obc_lmp_confirm(struct obc_air_lmp *,unsigned);
void obc_lmp_trace_state(struct obc_air_lmp *);
int obc_lmp_step(struct obc_air_lmp *);
int obc_lmp_ready(const struct obc_air_lmp *);
int obc_lmp_decide(struct obc_air_lmp *,int);
#endif
