#ifndef BR_PENDING_H
#define BR_PENDING_H

#include "br_attempt.h"

/* Private to the attempt owner, which zeroizes inputs on all terminal paths. */
int br_dh_start_pending(struct br_dhcheck *x, struct br_compare *c, const struct br_exchange *key,
                const uint8_t scalar[32], const struct br_identity *local,
                const struct br_identity *peer, uint64_t now,
                struct br_link_inputs *inputs);
int br_async_decide_pending(struct br_async *s, uint32_t epoch, unsigned agree,
                    const uint8_t scalar[32], uint64_t now,
                struct br_link_inputs *inputs);
#endif
