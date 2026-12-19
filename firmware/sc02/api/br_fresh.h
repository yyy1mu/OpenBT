#ifndef BR_FRESH_H
#define BR_FRESH_H

#include <stddef.h>
#include <stdint.h>

enum { BR_FRESH_INVALID = -1, BR_FRESH_UNAVAILABLE = -2,
       BR_FRESH_REJECTED = -3, BR_FRESH_MATH_ERROR = -4 };

/* A trusted CSPRNG must return the exact count of fresh bytes or fail.
 * The caller owns the material for a single attempt and must clear it on exit. */
typedef int (*br_random_read)(void *context, uint8_t *bytes, size_t count);
struct br_fresh {
    uint8_t scalar[32];
    uint8_t nonce[16];
    uint8_t point[64];
};
/* Generate the key before exchange and draw the nonce only after both public
 * keys have been exchanged. Any failure invalidates the entire material. */
int br_fresh_key(struct br_fresh *out, br_random_read read_bytes, void *context);
int br_fresh_nonce(struct br_fresh *out, br_random_read read_bytes, void *context);
void br_fresh_clear(struct br_fresh *out);

#endif
