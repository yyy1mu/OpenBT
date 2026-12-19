#ifndef BR_DRBG_H
#define BR_DRBG_H

#include "br_fresh.h"
#include "mbedtls/hmac_drbg.h"

/* Zero-initialize, never copy. One serialized owner per attempt must close on
 * every exit. Supply 48 fresh bytes from a trusted source on each open. */
struct br_drbg {
    mbedtls_hmac_drbg_context ctx;
    unsigned next;
};
int br_drbg_open(struct br_drbg *, uint32_t task, uint32_t link, uint32_t attempt,
                 br_random_read source, void *context);
int br_drbg_read(void *context, uint8_t *bytes, size_t count);
void br_drbg_close(struct br_drbg *);

#endif
