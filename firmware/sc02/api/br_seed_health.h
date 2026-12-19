#ifndef BR_SEED_HEALTH_H
#define BR_SEED_HEALTH_H
#include <stdint.h>
static int invalid_seed(const uint8_t *seed)
{
    unsigned a = 0, b = 0, c = 0, ab = 0, ac = 0, bc = 0;
    for (unsigned i = 0; i < 16; ++i) {
        a |= seed[i]; b |= seed[i+16]; c |= seed[i+32];
        ab |= seed[i] ^ seed[i+16];
        ac |= seed[i] ^ seed[i+32];
        bc |= seed[i+16] ^ seed[i+32];
    }
    return !a | !b | !c | !ab | !ac | !bc;
}

#endif
