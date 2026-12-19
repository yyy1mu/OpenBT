#ifndef OBC_POLL_H
#define OBC_POLL_H
#include "obc_query.h"
struct obc_poll {
    struct obc_query query;
    uint64_t started;
    size_t offset, pending;
};
void obc_poll_start(struct obc_poll *p, uint32_t session);
int obc_poll_step(struct obc_poll *p);
#endif
