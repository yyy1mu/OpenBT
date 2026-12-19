#ifndef OBC_TX_H
#define OBC_TX_H
#include <stdint.h>
enum obc_tx_result { OBC_TX_QUEUED, OBC_TX_BUSY, OBC_TX_INVALID, OBC_TX_INTERRUPTED, OBC_TX_READY, OBC_TX_BLOCKED };
enum obc_tx_result obc_tx_submit(uint32_t epoch, uint32_t id, unsigned lt, unsigned type,
                                unsigned llid, const uint8_t *data, unsigned length);
enum obc_tx_result obc_tx_start_state(void);
enum obc_tx_result obc_tx_rearm(uint32_t generation);
#endif
