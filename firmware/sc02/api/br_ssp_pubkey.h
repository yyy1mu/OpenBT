#ifndef BR_SSP_PUBKEY_H
#define BR_SSP_PUBKEY_H

#include <stdint.h>
#include <stddef.h>

enum { BR_SSP_INVALID_KEY = -3, BR_SSP_UNSUPPORTED = -2, BR_SSP_ERROR = -1, BR_SSP_MORE = 0, BR_SSP_READY = 1 };
struct br_ssp_rx {
    uint8_t local_x[32];
    uint8_t peer[64];
    uint8_t tid;
    uint8_t next;
};

/* LMP body only. Points in the API use big-endian X || Y. Buffers must be distinct.
 * Send index 0 first and advance only on the corresponding LMP_accepted.
 * Feed each in-order, ARQ-deduplicated PDU once. Cancel on timeout or refusal. */
size_t br_ssp_encode(const uint8_t point[64], unsigned tid, unsigned index, uint8_t pdu[17]);
int br_ssp_begin(struct br_ssp_rx *rx, const uint8_t local[64], unsigned tid);
void br_ssp_cancel(struct br_ssp_rx *rx);
int br_ssp_feed_detail(struct br_ssp_rx *rx, const uint8_t *pdu, size_t len, uint8_t point[64]);
int br_ssp_feed(struct br_ssp_rx *rx, const uint8_t *pdu, size_t len, uint8_t point[64]);

#endif
