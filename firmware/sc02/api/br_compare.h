#ifndef BR_COMPARE_H
#define BR_COMPARE_H

#include "br_exchange.h"

/* Semantic events only. Values are MSB-first. BC_LOCAL_OK authorizes the
 * next authentication step only, never a link key, binding or service. */
enum { BC_COMMIT = 1, BC_NUMBER, BC_ACK, BC_REFUSE };
enum { BC_IDLE, BC_SEND_COMMIT, BC_WAIT_COMMIT, BC_SEND_NA, BC_WAIT_NA,
       BC_SEND_ACK_A, BC_WAIT_ACK_A, BC_SEND_NB, BC_WAIT_NB, BC_SEND_ACK_B,
       BC_WAIT_ACK_B, BC_PROMPT, BC_LOCAL_OK, BC_INVALID, BC_CANCELLED,
       BC_EXPIRED, BC_REJECTED, BC_MISMATCH };

struct br_compare_msg {
    uint8_t kind;
    uint8_t data[16];
};

struct br_compare {
    uint64_t deadline;
    uint32_t epoch;
    uint8_t phase, digits_read;
    struct br_compare_msg tx;
    uint8_t ax[32], bx[32], na[16], nb[16], commit[16];
};

int br_compare_start(struct br_compare *c, const struct br_exchange *key,
                     const uint8_t nonce[16], uint64_t now, uint64_t deadline);
int br_compare_tick(struct br_compare *c, uint64_t now);
void br_compare_cancel(struct br_compare *c);
int br_compare_sent(struct br_compare *c, uint32_t epoch, unsigned kind, uint64_t now);
int br_compare_receive(struct br_compare *c, uint32_t epoch, unsigned kind,
                       const uint8_t *data, size_t len, uint64_t now);
int br_compare_display(struct br_compare *c, uint64_t now, char digits[7]);
int br_compare_decide(struct br_compare *c, uint32_t epoch, unsigned agree, uint64_t now);

#endif
