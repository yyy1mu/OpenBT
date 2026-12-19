#ifndef BR_SC_H_H
#define BR_SC_H_H
#include "br_link_order.h"

/* Core 5.4 Vol 2 Part H 7.7.6-8. All octet arrays use MSB-first math order.
 * Use the current BR_LINK_* role. Keep ACO pending until mutual authentication. */
struct br_sc_auth {
    uint8_t local_sres[4], peer_sres[4], aco[8];
};

int br_sc_h4(const uint8_t link[16], unsigned role, const uint8_t local[6],
             const uint8_t peer[6], uint8_t device[16]);
int br_sc_h5(const uint8_t device[16], unsigned role, const uint8_t local_rand[16],
             const uint8_t peer_rand[16], struct br_sc_auth *out);
int br_sc_h3(const uint8_t link[16], unsigned role, const uint8_t local[6],
             const uint8_t peer[6], const uint8_t aco[8], uint8_t aes[16]);
#endif
