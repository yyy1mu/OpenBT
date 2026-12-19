#ifndef OBC_CRYPTO_COMMAND_H
#define OBC_CRYPTO_COMMAND_H
#include "obc_config.h"
enum obc_op { OBC_PAUSE, OBC_RESUME, OBC_RETIRE, OBC_QUERY };
enum obc_rc { CMD_INVALID, CMD_BUSY, CMD_INTERRUPTED, CMD_CANCELLED, CMD_TIMEOUT,
              CMD_PROTOCOL, CMD_HALTED, CMD_REJECTED, CMD_OK };
struct obc_reply {
    enum obc_rc rc;
    uint8_t held, quiet, retired, tx_seqn, rx_seqn, halt_requested, stopped;
};
struct obc_reply obc_command(const struct obc_config_ticket *ticket, enum obc_op op,
                             uint32_t ticks, const volatile uint32_t *cancel);
int obc_air_enable(const struct obc_config_ticket *ticket,uint32_t ticks,int (*cancel)(void));
int obc_start_accept(struct obc_config_ticket *ticket,uint32_t epoch,uint32_t id,
                     unsigned lt,unsigned tx_next,unsigned rx_next,const uint8_t key[16],
                     const uint8_t iv[8],uint32_t ticks,int (*cancel)(void));
enum obc_session_fault {
    SESSION_TASK=1, SESSION_EPOCH, SESSION_TICKET, SESSION_HALTED,
    SESSION_CONFIG, SESSION_PROBE, SESSION_MODE, SESSION_GENERATION
};
struct obc_session_diag {
    uint32_t first_fault;
    uint8_t cause,words,cfg,probe,mode,generation,config_status,event_status;
};
int obc_air_session_check(const struct obc_config_ticket *,struct obc_session_diag *);
int obc_air_session_live(const struct obc_config_ticket *);
int obc_air_abort(int error);
#endif
