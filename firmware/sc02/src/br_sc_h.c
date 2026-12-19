#include "br_sc_h.h"
#include "br_hash.h"
#include "mbedtls/platform_util.h"
#include <string.h>

static int ordered(uint8_t *dst, unsigned role, const uint8_t *local,
                   const uint8_t *peer, size_t n)
{
    if (!local || !peer || (role != BR_LINK_CENTRAL && role != BR_LINK_PERIPHERAL)) return -1;
    memcpy(dst, role == BR_LINK_CENTRAL ? local : peer, n);
    memcpy(dst + n, role == BR_LINK_CENTRAL ? peer : local, n);
    return 0;
}

static int derive(const uint8_t *link, unsigned role, const uint8_t *local,
                  const uint8_t *peer, const uint8_t *aco, uint8_t *out)
{
    uint8_t msg[24], digest[32];
    int rc = -1;
    if (!out) return -1;
    if (link && !ordered(msg + 4, role, local, peer, 6)) {
        memcpy(msg, aco ? "btak" : "btdk", 4);
        if (aco) memcpy(msg + 16, aco, 8);
        rc = br_hash_hmac(link, 16, msg, aco ? 24 : 16, digest);
    }
    if (rc) mbedtls_platform_zeroize(out, 16);
    else memcpy(out, digest, 16);
    mbedtls_platform_zeroize(msg, sizeof msg);
    mbedtls_platform_zeroize(digest, sizeof digest);
    return rc ? -1 : 0;
}

int br_sc_h4(const uint8_t link[16], unsigned role, const uint8_t local[6],
             const uint8_t peer[6], uint8_t device[16])
{
    return derive(link, role, local, peer, NULL, device);
}

int br_sc_h5(const uint8_t device[16], unsigned role, const uint8_t local_rand[16],
             const uint8_t peer_rand[16], struct br_sc_auth *out)
{
    uint8_t msg[32], digest[32];
    int rc = -1;
    if (!out) return -1;
    if (device && !ordered(msg, role, local_rand, peer_rand, 16))
        rc = br_hash_hmac(device, 16, msg, sizeof msg, digest);
    if (rc) {
        mbedtls_platform_zeroize(out, sizeof *out);
    } else {
        memcpy(out->local_sres, digest + (role == BR_LINK_CENTRAL ? 0 : 4), 4);
        memcpy(out->peer_sres, digest + (role == BR_LINK_CENTRAL ? 4 : 0), 4);
        memcpy(out->aco, digest + 8, 8);
    }
    mbedtls_platform_zeroize(msg, sizeof msg);
    mbedtls_platform_zeroize(digest, sizeof digest);
    return rc ? -1 : 0;
}

int br_sc_h3(const uint8_t link[16], unsigned role, const uint8_t local[6],
             const uint8_t peer[6], const uint8_t aco[8], uint8_t aes[16])
{
    if (!aco) {
        if (aes) mbedtls_platform_zeroize(aes, 16);
        return -1;
    }
    return derive(link, role, local, peer, aco, aes);
}
