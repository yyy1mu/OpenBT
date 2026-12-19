#ifndef OBC_SC_START_H
#define OBC_SC_START_H
#include "obc_crypto_command.h"
#include <stddef.h>
enum obc_pause_phase { OBC_PAUSE_IDLE,OBC_PAUSE_DRAIN,OBC_PAUSE_TX,OBC_PAUSE_STOP,
                       OBC_PAUSE_START,OBC_RESUME_READY,OBC_RESUME_TX };
struct obc_pause {
    uint64_t started;
    uint32_t ticket_base;
    uint8_t phase,used,next_iv[8],previous[4][8];
};
struct obc_sc_start {
    struct obc_pause pause;
    uint64_t deadline;
    uint32_t task,epoch,attempt;
    uint8_t lt,phase,key[16],iv[8];
    struct obc_config_ticket ticket;
};
void obc_sc_authenticated(void *,uint32_t,const uint8_t [16],const uint8_t [16],const uint8_t [8]);
int obc_sc_request(struct obc_sc_start *,uint32_t,uint32_t,const uint8_t *,size_t,unsigned,unsigned,uint32_t,int (*)(void));
int obc_sc_acked(struct obc_sc_start *,uint32_t,uint32_t,unsigned);
void obc_sc_clear(struct obc_sc_start *);
#endif
