#ifndef BR_HASH_H
#define BR_HASH_H

#include <stddef.h>
#include <stdint.h>

int br_hash_sha256(const uint8_t *msg, size_t len, uint8_t out[32]);
int br_hash_hmac(const uint8_t *key, size_t key_len, const uint8_t *msg,
                 size_t len, uint8_t out[32]);

#endif
