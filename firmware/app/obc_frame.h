#ifndef OBC_FRAME_H
#define OBC_FRAME_H
#include <stdint.h>
#include <stddef.h>
#define OBC_H4_MAX 259u
#define OBC_RAW_MAX (OBC_H4_MAX+15u)
#define OBC_WIRE_MAX (2u*OBC_RAW_MAX+2u)
struct obc_decoder {
    uint32_t session, expected;
    unsigned used, state;
    uint8_t raw[OBC_RAW_MAX];
};
void obc_reset(struct obc_decoder *d, uint32_t session, uint32_t expected);
int obc_feed(struct obc_decoder *d, uint8_t byte, int from_host);
const uint8_t *obc_payload(const struct obc_decoder *d);
int obc_encode(uint8_t *out, size_t capacity, uint32_t session, uint32_t seq,
               const uint8_t *h4, size_t len, int from_host);
#endif
