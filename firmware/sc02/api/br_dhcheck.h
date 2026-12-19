#ifndef BR_DHCHECK_H
#define BR_DHCHECK_H

#include "br_compare.h"

enum { BD_CHECK = 1, BD_ACK, BD_REFUSE };
enum { BD_IDLE, BD_SEND_CHECK, BD_WAIT_ACK, BD_WAIT_CHECK, BD_SEND_ACK,
       BD_DONE, BD_TIMEOUT, BD_CANCELLED, BD_REFUSED, BD_INVALID, BD_MISMATCH };

struct br_identity {
    uint8_t address[6];
    uint8_t auth, oob, io;
};

struct br_dh_msg {
    uint8_t kind;
    uint8_t value[16];
};

struct br_dhcheck {
    uint64_t deadline;
    uint32_t epoch;
    uint8_t first, phase;
    struct br_dh_msg tx;
    uint8_t own[16], expected[16];
};

/* The offline caller supplies the same identity metadata used during negotiation.
 * Starting consumes the local comparison decision. BD_DONE covers only the
 * check exchange and grants no key, service access or binding. */
int br_dh_start(struct br_dhcheck *x, struct br_compare *c, const struct br_exchange *key,
                const uint8_t scalar[32], const struct br_identity *local,
                const struct br_identity *peer, uint64_t now);
int br_dh_tick(struct br_dhcheck *x, uint64_t now);
void br_dh_cancel(struct br_dhcheck *x);
int br_dh_sent(struct br_dhcheck *x, uint32_t epoch, unsigned kind, uint64_t now);
int br_dh_receive(struct br_dhcheck *x, uint32_t epoch, unsigned kind,
                  const uint8_t *value, size_t len, uint64_t now);

#endif
