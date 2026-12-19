#include "mbedtls/platform_util.h"

void mbedtls_platform_zeroize(void *p, size_t n)
{
    volatile unsigned char *b = p;
    while (n--) *b++ = 0;
}
