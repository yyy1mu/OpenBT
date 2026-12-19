#include "br_fresh.h"
#include "br_p256.h"
#include "p256-m.h"
#include "mbedtls/platform_util.h"
#include <string.h>

void br_fresh_clear(struct br_fresh *out)
{
    if (out) mbedtls_platform_zeroize(out, sizeof *out);
}

static unsigned equal_block(const uint8_t a[16], const uint8_t b[16])
{
    volatile unsigned diff = 0;
    for (unsigned i = 0; i < 16; ++i) diff |= a[i] ^ b[i];
    unsigned same = diff == 0;
    diff = 0;
    return same;
}

static uint32_t complement(uint8_t out[32], const uint8_t d[32])
{
    static const uint8_t order[32] = {
        0xff,0xff,0xff,0xff,0x00,0x00,0x00,0x00,
        0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,
        0xbc,0xe6,0xfa,0xad,0xa7,0x17,0x9e,0x84,
        0xf3,0xb9,0xca,0xc2,0xfc,0x63,0x25,0x51
    };
    uint32_t borrow = 0, smaller = 0;
    for (unsigned i = 32; i-- > 0;) {
        uint32_t diff = (uint32_t)order[i] - d[i] - borrow;
        borrow = diff >> 31;
        out[i] = (uint8_t)diff;
        smaller = ((uint32_t)out[i] - d[i] - smaller) >> 31;
    }
    return smaller;
}

/* Core 5.4 Vol 2 Part H 7.6. For a validated draw d, choose min(d, r-d).
 * Since r is odd, every scalar in [1, floor(r/2)] has two preimages. */
static void br_scalar(uint8_t out[32], const uint8_t d[32])
{
    uint32_t mask = 0u - complement(out, d);
    for (unsigned i = 0; i < 32; ++i)
        out[i] = (uint8_t)((out[i] & mask) | (d[i] & ~mask));
}

int br_fresh_key(struct br_fresh *out, br_random_read read_bytes, void *context)
{
    if (!out) return BR_FRESH_INVALID;
    br_fresh_clear(out);
    if (!read_bytes) return BR_FRESH_UNAVAILABLE;
    uint8_t draw[32] = {0};
    int rc = BR_FRESH_UNAVAILABLE;
    if (read_bytes(context, draw, sizeof draw) != (int)sizeof draw) goto done;
    rc = BR_FRESH_REJECTED;
    if (equal_block(draw, draw+16) || p256_validate_privkey(draw) != P256_SUCCESS) goto done;
    br_scalar(out->scalar, draw);
    rc = BR_FRESH_MATH_ERROR;
    if (br_p256_public(out->scalar, 32, out->point)) goto done;
    rc = 0;
done:
    mbedtls_platform_zeroize(draw, sizeof draw);
    if (rc) br_fresh_clear(out);
    return rc;
}

int br_fresh_nonce(struct br_fresh *out, br_random_read read_bytes, void *context)
{
    static const uint8_t zero[16];
    if (!out) return BR_FRESH_INVALID;
    int rc = BR_FRESH_INVALID;
    uint8_t other[32] = {0};
    if (!equal_block(out->nonce, zero) || p256_validate_privkey(out->scalar) != P256_SUCCESS)
        goto done;
    rc = BR_FRESH_UNAVAILABLE;
    if (!read_bytes || read_bytes(context, out->nonce, 16) != 16) goto done;
    /* Check both candidate representations without keeping the original draw. */
    complement(other, out->scalar);
    rc = BR_FRESH_REJECTED;
    if (equal_block(out->nonce, zero) |
        equal_block(out->nonce, out->scalar) | equal_block(out->nonce, out->scalar+16) |
        equal_block(out->nonce, other) | equal_block(out->nonce, other+16)) goto done;
    rc = 0;
done:
    mbedtls_platform_zeroize(other, sizeof other);
    if (rc) br_fresh_clear(out);
    return rc;
}
