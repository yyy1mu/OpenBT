#include "br_drbg.h"
#include "mbedtls/platform_util.h"
#include <string.h>

static void put_be32(uint8_t *p, uint32_t n)
{
    for (unsigned i = 0; i < 4; ++i) p[i] = (uint8_t)(n >> (24 - i*8));
}

#include "br_seed_health.h"

void br_drbg_close(struct br_drbg *g)
{
    if (!g) return;
    mbedtls_hmac_drbg_free(&g->ctx);
    mbedtls_platform_zeroize(g, sizeof *g);
}

int br_drbg_open(struct br_drbg *g, uint32_t task, uint32_t link, uint32_t attempt,
                 br_random_read source, void *context)
{
    static const uint8_t label[] = "BR-SSP-v1";
    enum { SEED = 48, IDS = SEED + sizeof label - 1 };
    if (!g || g->next || !source || !task || !link || !attempt) return -1;
    const mbedtls_md_info_t *md = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
    if (!md) return -1;
    uint8_t material[IDS+12] = {0};
    int rc = -1;
    mbedtls_hmac_drbg_init(&g->ctx);
    if (source(context, material, SEED) != SEED || invalid_seed(material)) goto done;
    memcpy(material+SEED, label, sizeof label-1);
    put_be32(material+IDS, task);
    put_be32(material+IDS+4, link);
    put_be32(material+IDS+8, attempt);
    rc = mbedtls_hmac_drbg_seed_buf(&g->ctx, md, material, sizeof material);
done:
    mbedtls_platform_zeroize(material, sizeof material);
    if (rc) br_drbg_close(g);
    else g->next = 32;
    return rc;
}

int br_drbg_read(void *context, uint8_t *bytes, size_t count)
{
    struct br_drbg *g = context;
    int valid = bytes && (count == 32 || count == 16);
    if (!valid || !g || g->next != count || mbedtls_hmac_drbg_random(&g->ctx, bytes, count)) {
        if (valid) mbedtls_platform_zeroize(bytes, count);
        br_drbg_close(g);
        return -1;
    }
    if (count == 32) g->next = 16;
    else br_drbg_close(g);
    return (int)count;
}
