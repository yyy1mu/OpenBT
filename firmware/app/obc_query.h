#ifndef OBC_QUERY_H
#define OBC_QUERY_H
#include "obc_frame.h"
#include "obc_air_cmd.h"
struct br_ram_seed;
struct obc_query {
    struct obc_decoder rx;
    uint32_t executed;
    uint8_t (*air)(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream);
    uint8_t (*secure)(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream,struct br_ram_seed *seed);
    uint8_t (*watch)(uint32_t stream,uint32_t task,uint8_t out[OBC_ACK_REPORT_SIZE]);
    uint8_t (*start_report)(uint32_t stream,uint32_t task,uint8_t out[OBC_START_REPORT_SIZE]);
    uint8_t (*bond)(uint8_t *,uint32_t,struct br_ram_seed *,unsigned,uint32_t,const uint8_t *);
    uint32_t launch,stream,task,next;
    unsigned saved;
    int size;
    uint8_t previous[OBC_RAW_MAX], reply[2*(15+14+OBC_AIR_RESULT_SIZE)+2];
};
void obc_query_start(struct obc_query *q, uint32_t session);
int obc_query_step(struct obc_query *q, uint8_t v);
#endif
