#ifndef OBC_RX_H
#define OBC_RX_H
#include <stdint.h>
struct obc_rx_reader {
    uint32_t words[12], generation, finished;
    unsigned next;
};
struct obc_rx_packet {
    uint64_t count;
    uint32_t epoch, ticket, slot;
    uint8_t lt, seqn, type, llid, length, data[27];
};
enum obc_rx_result {
    OBC_RX_PACKET, OBC_RX_WAIT, OBC_RX_INTERRUPTED, OBC_RX_STALE, OBC_RX_INVALID, OBC_RX_START
};
void obc_rx_reset(struct obc_rx_reader *reader);
enum obc_rx_result obc_rx_poll(struct obc_rx_reader *reader, uint32_t epoch, unsigned lt,
                               struct obc_rx_packet *packet);
#endif
