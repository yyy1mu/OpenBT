#ifndef BR_DM1_DELIVERY_H
#define BR_DM1_DELIVERY_H
#include "br_pages.h"
#include "br_drbg.h"
#include "br_post.h"

enum { BR_PAGES=1, BR_IO, BR_SSP, BR_AUTH };
enum { BR_DRAIN=-2, BR_ERROR=-1, BR_IDLE=0, BR_WAIT=1, BR_DELIVERED=2, BR_DUPLICATE=3 };

struct br_pending_dm1 {
    uint64_t token;
    uint32_t ticket;
    uint8_t len, data[18];
};
struct br_delivery {
    struct br_route route;
    uint32_t last_rx;
    uint64_t deadline;
    unsigned phase;
    struct br_pending_dm1 tx;
    struct br_pages pages;
    struct br_io io;
    struct br_ssp_lmp ssp;
    struct br_drbg generator;
    struct br_post post;
    br_random_read auth_draw;
    void *auth_source;
};
typedef int (*br_submit_dm1)(uint32_t, uint32_t, unsigned, const uint8_t *, unsigned, uint32_t *);
typedef int (*br_query_ack)(uint32_t, uint32_t, uint32_t);

/* One serialized owner, zero initialized. Stop or drain the radio before reuse
 * after BR_DRAIN. Service a pending TX before consuming a response. On RX
 * BR_WAIT retain the queue head. A protocol error can leave a rejection ready. */
int br_delivery_open(struct br_delivery *, struct br_route, unsigned role,
                     const uint8_t local[6], const uint8_t peer[6], uint64_t now, uint64_t deadline);
int br_delivery_page(struct br_delivery *, struct br_route, const uint8_t *, size_t, uint64_t now);
int br_delivery_io(struct br_delivery *, struct br_route, const struct br_identity *,
                   unsigned first, uint64_t now);
int br_delivery_start(struct br_delivery *, struct br_route, uint64_t now,
                      br_random_read, void *, br_link_consumer, void *);
/* A seeded delivery owns its generator. Never copy a live delivery. Drive
 * exchange and timeouts through delivery functions and cancel before reuse.
 * Seed failure ends the route. The provider is borrowed only during start. */
int br_delivery_start_seeded(struct br_delivery *, struct br_route, uint64_t now,
                             br_random_read seed, void *, br_link_consumer, void *);
/* Post must have collected this SSP attempt's link key. The challenge
 * provider remains borrowed until cancellation or authentication completes. */
int br_delivery_auth(struct br_delivery *, struct br_route, uint64_t now, br_random_read, void *);
int br_delivery_service(struct br_delivery *, struct br_route, uint64_t now, br_submit_dm1, br_query_ack);
int br_delivery_receive(struct br_delivery *, struct br_route, uint32_t ticket, unsigned dh1,
                        const uint8_t *, size_t, uint64_t now);
int br_delivery_cancel(struct br_delivery *, struct br_route);
#endif
