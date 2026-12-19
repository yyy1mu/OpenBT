#include "br_hash.h"
#include "mbedtls/sha256.h"
#include "mbedtls/platform_util.h"
#include <string.h>

static int hash_parts(const uint8_t *prefix, size_t plen, const uint8_t *msg,
                      size_t len, uint8_t out[32])
{
    mbedtls_sha256_context ctx;
    mbedtls_sha256_init(&ctx);
    int rc = mbedtls_sha256_starts(&ctx, 0);
    if (!rc && plen) rc = mbedtls_sha256_update(&ctx, prefix, plen);
    if (!rc && len) rc = mbedtls_sha256_update(&ctx, msg, len);
    if (!rc) rc = mbedtls_sha256_finish(&ctx, out);
    mbedtls_sha256_free(&ctx);
    return rc;
}

int br_hash_sha256(const uint8_t *msg, size_t len, uint8_t out[32])
{
    if (!out) return -1;
    if ((!msg && len) || hash_parts(NULL, 0, msg, len, out)) {
        mbedtls_platform_zeroize(out, 32);
        return -1;
    }
    return 0;
}

int br_hash_hmac(const uint8_t *key, size_t key_len, const uint8_t *msg,
                 size_t len, uint8_t out[32])
{
    if (!out) return -1;
    uint8_t pad[64] = {0}, inner[32];
    int status = -1;
    if ((!key && key_len) || (!msg && len)) goto done;
    if (key_len > sizeof pad) {
        if (br_hash_sha256(key, key_len, pad)) goto done;
    } else if (key_len) {
        memcpy(pad, key, key_len);
    }
    for (size_t i = 0; i < sizeof pad; ++i) pad[i] ^= 0x36;
    if (hash_parts(pad, sizeof pad, msg, len, inner)) goto done;
    for (size_t i = 0; i < sizeof pad; ++i) pad[i] ^= 0x36 ^ 0x5c;
    if (hash_parts(pad, sizeof pad, inner, sizeof inner, out)) goto done;
    status = 0;
done:
    mbedtls_platform_zeroize(inner, sizeof inner);
    mbedtls_platform_zeroize(pad, sizeof pad);
    if (status) mbedtls_platform_zeroize(out, 32);
    return status;
}
