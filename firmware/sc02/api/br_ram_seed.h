#ifndef BR_RAM_SEED_H
#define BR_RAM_SEED_H
#include "br_fresh.h"
#include "mbedtls/hmac_drbg.h"

/* Volatile, zero-initialized, serialized, never copied. The trusted source
 * must provide 48 fresh bytes on every launch, including warm resets. */
struct br_ram_seed {
    mbedtls_hmac_drbg_context root;
    unsigned remaining;
};
int br_ram_open(struct br_ram_seed *, br_random_read, void *);
int br_ram_read(void *, uint8_t *, size_t);
void br_ram_close(struct br_ram_seed *);
#endif
