#ifndef BR_P256_H
#define BR_P256_H

#include <stddef.h>
#include <stdint.h>

/* Big-endian scalars and raw X || Y points. Nonzero means failure and
 * clears the full fixed-size output when supplied. No wire conversion. */
int br_p256_validate(const uint8_t *peer, size_t peer_len);
int br_p256_public(const uint8_t *scalar, size_t scalar_len, uint8_t point[64]);
int br_p256_shared(const uint8_t *scalar, size_t scalar_len,
                   const uint8_t *peer, size_t peer_len, uint8_t secret[32]);

#endif
