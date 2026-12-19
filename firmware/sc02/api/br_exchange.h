#ifndef BR_EXCHANGE_H
#define BR_EXCHANGE_H

#include "br_ssp_pubkey.h"

enum {
    BX_IDLE, BX_SEND, BX_WAIT, BX_RECEIVE, BX_ACCEPT, BX_REJECT,
    BX_DONE, BX_CANCELLED, BX_TIMEOUT, BX_INVALID, BX_REFUSED
};

struct br_offer {
    uint64_t token;
    uint8_t data[17];
    uint8_t len;
};

struct br_exchange {
    struct br_offer tx;
    struct br_ssp_rx rx;
    uint64_t deadline;
    uint32_t epoch;
    uint8_t local[64], peer[64];
    uint8_t first, tid, chunk, serial, phase, reason;
};

/* Use one fresh nonzero epoch per attempt and monotonic absolute times.
 * Route only this attempt's ordered, deduplicated exchange PDUs to input.
 * A nonempty tx is one pending offer. Signal sent once after link delivery.
 * Only br_exchange_peer publishes a result, after both halves complete. */
int br_exchange_start(struct br_exchange *x, const uint8_t local[64], unsigned first,
                      unsigned tid, uint32_t epoch, uint64_t now, uint64_t deadline);
int br_exchange_tick(struct br_exchange *x, uint64_t now);
int br_exchange_sent(struct br_exchange *x, uint64_t token, uint64_t now);
int br_exchange_input(struct br_exchange *x, const uint8_t *pdu, size_t len, uint64_t now);
int br_exchange_peer(const struct br_exchange *x, uint8_t peer[64]);
void br_exchange_cancel(struct br_exchange *x);

#endif
