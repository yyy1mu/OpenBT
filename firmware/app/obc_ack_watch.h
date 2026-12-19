#ifndef OBC_ACK_WATCH_H
#define OBC_ACK_WATCH_H
#include "obc_air_cmd.h"

struct obc_ack_watch {
    uint64_t start,last,issued,gap,latency,end;
    uint32_t task,epoch,samples,busy,edges,occupied;
    uint16_t base[8],counts[8];
    uint8_t flags,pending,was_busy,closed;
};
void obc_ack_watch_poll(struct obc_ack_watch *,uint32_t task,uint32_t epoch,uint64_t deadline);
void obc_ack_watch_end(struct obc_ack_watch *);
void obc_ack_watch_pack(const struct obc_ack_watch *,uint8_t out[OBC_ACK_REPORT_SIZE]);
#endif
