#ifndef BR_POST_H
#define BR_POST_H
#include "br_ssp_lmp.h"
struct br_route { uint32_t task, link, attempt; };
#include "br_sc_auth.h"

/* One zeroed owner per negotiated SC route, fresh attempt ID, fixed roles.
 * Use br_post_collect as the SSP consumer. Cancel on disconnect or rejection.
 * Serialize TX completions before deduplicated LMP input. Consumers must not
 * re-enter and only borrow keys during the callback. No encryption is enabled here. */
struct br_post {
    struct br_route route;
    uint64_t deadline;
    unsigned role, phase;
    uint8_t local[6], peer[6], link[16];
    struct br_sc_session auth;
};
typedef void (*br_authenticated)(void *,uint32_t,const uint8_t link[16],
                                 const uint8_t aes[16],const uint8_t aco[8]);
int br_post_open(struct br_post *,struct br_route,unsigned,const uint8_t [6],const uint8_t [6],uint64_t,uint64_t);
void br_post_collect(void *,uint32_t,const uint8_t [16]);
int br_post_reconnect(struct br_post *,struct br_route,const uint8_t [16],uint64_t,br_random_read,void *);
int br_post_start(struct br_post *,struct br_route,const struct br_ssp_lmp *,uint64_t,br_random_read,void *);
int br_post_peek(struct br_post *,struct br_route,struct br_offer *,uint64_t);
int br_post_delivered(struct br_post *,struct br_route,uint64_t,uint64_t);
int br_post_receive(struct br_post *,struct br_route,const uint8_t *,size_t,uint64_t,br_random_read,void *);
int br_post_finish(struct br_post *,struct br_route,uint64_t,br_authenticated,void *);
int br_post_cancel(struct br_post *,struct br_route);
void br_post_tick(struct br_post *,uint64_t);
#endif
