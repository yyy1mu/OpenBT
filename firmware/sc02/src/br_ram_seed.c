#include "br_ram_seed.h"
#include "br_seed_health.h"
#include "mbedtls/platform_util.h"
#include <string.h>

void br_ram_close(struct br_ram_seed *s)
{
    if (!s) return;
    mbedtls_hmac_drbg_free(&s->root);
    mbedtls_platform_zeroize(s, sizeof *s);
}

int br_ram_open(struct br_ram_seed *s, br_random_read source, void *arg)
{
    static const uint8_t label[] = "BR-RAM-SSP-v1";
    if (!s || s->remaining || !source) return -1;
    const mbedtls_md_info_t *md = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
    if (!md) return -1;
    uint8_t material[48 + sizeof label - 1] = {0};
    int rc = -1;
    mbedtls_hmac_drbg_init(&s->root);
    if (source(arg, material, 48) == 48 && !invalid_seed(material)) {
        memcpy(material + 48, label, sizeof label - 1);
        rc = mbedtls_hmac_drbg_seed_buf(&s->root, md, material, sizeof material);
    }
    mbedtls_platform_zeroize(material, sizeof material);
    if (rc) br_ram_close(s);
    else s->remaining = 1024;
    return rc;
}

int br_ram_read(void *context, uint8_t *out, size_t n)
{
    struct br_ram_seed *s = context;
    if (!s || !s->remaining || !out || n != 48 ||
        mbedtls_hmac_drbg_random(&s->root, out, n)) {
        if (out && n == 48) mbedtls_platform_zeroize(out, n);
        br_ram_close(s);
        return -1;
    }
    if (!--s->remaining) br_ram_close(s);
    return 48;
}
