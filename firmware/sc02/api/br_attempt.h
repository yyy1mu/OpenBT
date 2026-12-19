#ifndef BR_ATTEMPT_H
#define BR_ATTEMPT_H

#include "br_fresh.h"
#include "br_async.h"
#include "br_link_order.h"

enum { BA_IDLE, BA_PUBLIC, BA_COMPARE, BA_PROMPT, BA_CHECK, BA_CHECKED,
       BA_CANCELLED, BA_TIMEOUT, BA_REFUSED, BA_MISMATCH, BA_INVALID, BA_SOURCE, BA_DERIVED };

typedef void (*br_link_consumer)(void *context, uint32_t epoch, const uint8_t link[16]);

struct br_link_inputs {
    uint8_t shared[32], local_nonce[16], peer_nonce[16];
};

/* Zero-initialize once. One serialized owner supplies a fresh nonzero epoch,
 * monotonic time and ordered, deduplicated events. Do not copy live attempts.
 * The nonblocking, non-reentrant source and its context must stay valid through
 * public exchange, including final delivery. No further use after BA_COMPARE.
 * BA_CHECKED ends the offline checks without releasing a link key. */
struct br_attempt {
    uint64_t deadline;
    uint32_t epoch;
    uint8_t state;
    br_random_read read_bytes;
    void *source;
    struct br_fresh fresh;
    struct br_identity local, peer;
    struct br_exchange key;
    struct br_compare cmp;
    struct br_async auth;
    struct br_link_inputs inputs;
    unsigned role;
    br_link_consumer consume;
    void *link_context;
};
int br_attempt_start(struct br_attempt *s, const struct br_identity *local,
                     const struct br_identity *peer, unsigned first, unsigned tid,
                     uint32_t epoch, uint64_t now, uint64_t deadline,
                     br_random_read read_bytes, void *context);
/* Role is fixed through the exchange. Cancel on role change. The serialized,
 * non-reentrant consumer borrows the key only for the call. BA_DERIVED
 * signals local derivation only and grants no binding or service access. */
int br_attempt_start_link(struct br_attempt *s, const struct br_identity *local,
                     const struct br_identity *peer, unsigned first, unsigned tid,
                     uint32_t epoch, uint64_t now, uint64_t deadline,
                     br_random_read read_bytes, void *context,
                     unsigned role, br_link_consumer consume, void *link_context);
void br_attempt_tick(struct br_attempt *s, uint64_t now);
int br_attempt_cancel(struct br_attempt *s, uint32_t epoch);
/* BA_PUBLIC uses key.tx.token and raw PDU bytes. BA_COMPARE and BA_CHECK
 * use the pending message kind and semantic value from cmp.tx or auth.dh.tx. */
int br_attempt_sent(struct br_attempt *s, uint32_t epoch, unsigned channel,
                    uint64_t token, uint64_t now);
int br_attempt_receive(struct br_attempt *s, uint32_t epoch, unsigned channel,
                       unsigned kind, const uint8_t *data, size_t len, uint64_t now);
int br_attempt_display(struct br_attempt *s, uint32_t epoch, uint64_t now, char digits[7]);
int br_attempt_decide(struct br_attempt *s, uint32_t epoch, unsigned agree, uint64_t now);
#endif
