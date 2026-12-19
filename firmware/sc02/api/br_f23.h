#ifndef BR_F23_H
#define BR_F23_H

#include <stdint.h>

/* Ordered math inputs, not LMP byte arrays. Multi-octet fields are MSB first.
 * f2 order is supplied by the caller. For f3 the check sender is first. */
struct br_f23_party {
    uint8_t nonce[16];
    uint8_t address[6];
    uint8_t auth, oob, io;
};

int br_f2_btlk(const uint8_t w[32], const struct br_f23_party *first,
               const struct br_f23_party *second, uint8_t out[16]);
int br_f3_numeric(const uint8_t w[32], const struct br_f23_party *sender,
                  const struct br_f23_party *receiver, uint8_t out[16]);

#endif
