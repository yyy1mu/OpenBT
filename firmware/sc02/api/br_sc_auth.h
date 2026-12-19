#ifndef BR_SC_AUTH_H
#define BR_SC_AUTH_H
#include "br_sc_h.h"
#include "br_fresh.h"
#include "br_exchange.h"

/* Serialized Secure Connections authentication on an established shared key.
 * Start zeroed with a fresh nonzero epoch and the role at the first AU_RAND.
 * The caller owns the deadline, trusted random source and live link check.
 * Feed ordered, ARQ-deduplicated LMP bodies after processing the preceding
 * TX acknowledgement. Peeking only offers a PDU. The owner must match its
 * hardware completion to the offer token. Cancel on link loss. Buffers must be disjoint. */
struct br_sc_session {
    uint64_t deadline;
    uint32_t epoch;
    unsigned role;
    uint8_t tid, step, offered, crossed;
    uint8_t device[16], challenge[16], central_rand[16];
    struct br_sc_auth pending;
};

int br_sc_begin(struct br_sc_session *s, uint32_t epoch, unsigned role, unsigned first,
                const uint8_t link[16], const uint8_t local[6], const uint8_t peer[6],
                uint64_t now, uint64_t deadline, br_random_read draw, void *context);
int br_sc_peek(struct br_sc_session *s, struct br_offer *out, uint64_t now);
int br_sc_delivered(struct br_sc_session *s, uint64_t token, uint64_t now);
/* Only BR_SC_REDRAW requires br_sc_retry with fresh randomness. The Central
 * challenge must precede its collision rejection in the ordered input stream. */
enum { BR_SC_REDRAW = 1 };
int br_sc_retry(struct br_sc_session *s, uint32_t epoch, uint64_t now,
                br_random_read draw, void *context);
int br_sc_receive(struct br_sc_session *s, uint32_t epoch, const uint8_t *pdu,
                  size_t len, uint64_t now);
int br_sc_ready(const struct br_sc_session *, uint32_t epoch);
int br_sc_take(struct br_sc_session *s, uint32_t epoch, uint8_t aco[8], uint64_t now);
int br_sc_cancel(struct br_sc_session *s, uint32_t epoch);
void br_sc_tick(struct br_sc_session *s, uint64_t now);
#endif
