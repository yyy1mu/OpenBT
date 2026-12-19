#ifndef OBC_START_DIAG_H
#define OBC_START_DIAG_H
#include "obc_air_cmd.h"

enum obc_start_step {
    SC_OFF, SC_SNAPSHOT, SC_CONFIG, SC_HANDOFF, SC_QUERY, SC_MODE, SC_VERIFY, SC_ENQUEUE, SC_QUEUED
};
enum obc_start_wait { WAIT_SNAPSHOT, WAIT_HANDOFF, WAIT_QUERY, WAIT_MODE };
struct obc_start_diag {
    uint64_t since;
    uint32_t task,stream,first_fault,ticks[4],polls[4];
    int32_t error;
    uint8_t armed,stage,closed,snapshot,cfg,probe,query,mode,tx_rearmed;
};
extern struct obc_start_diag obc_start_diag;
void obc_diag_begin(uint32_t task);
void obc_diag_stage(enum obc_start_step next);
void obc_diag_finish(int error);
#endif
