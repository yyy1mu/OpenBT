#include "br_p256.h"
#include "p256-m.h"
#include <string.h>

int br_p256_validate(const uint8_t *peer, size_t peer_len)
{
    if (!peer || peer_len != 64) return -1;
    return p256_validate_pubkey(peer) == P256_SUCCESS ? 0 : -1;
}

int br_p256_public(const uint8_t *scalar, size_t scalar_len, uint8_t point[64])
{
    if (!point) return -1;
    if (scalar && scalar_len == 32 &&
        p256_public_from_private(point, scalar) == P256_SUCCESS) return 0;
    memset(point, 0, 64);
    return -1;
}

int br_p256_shared(const uint8_t *scalar, size_t scalar_len,
                   const uint8_t *peer, size_t peer_len, uint8_t secret[32])
{
    if (!secret) return -1;
    if (scalar && scalar_len == 32 && peer && peer_len == 64 &&
        p256_ecdh_shared_secret(secret, scalar, peer) == P256_SUCCESS) return 0;
    memset(secret, 0, 32);
    return -1;
}
