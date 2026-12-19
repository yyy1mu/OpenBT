#include "br_f23.h"
#include "br_hash.h"
#include <string.h>

static void clear_bytes(uint8_t *p, size_t n)
{
    volatile uint8_t *b = p;
    while (n--) *b++ = 0;
}

static int calculate(const uint8_t *w, const struct br_f23_party *a,
                     const struct br_f23_party *b, int numeric, uint8_t *out)
{
    if (!out) return -1;
    if (!w || !a || !b) {
        clear_bytes(out, 16);
        return -1;
    }
    uint8_t message[63] = {0}, hash[32];
    memcpy(message, a->nonce, 16);
    memcpy(message+16, b->nonce, 16);
    unsigned pos = 32;
    if (numeric) {
        pos += 16; /* R = 0 for Numeric Comparison. */
        message[pos++] = a->auth;
        message[pos++] = a->oob;
        message[pos++] = a->io;
    } else {
        memcpy(message+pos, "btlk", 4);
        pos += 4;
    }
    memcpy(message+pos, a->address, 6);
    memcpy(message+pos+6, b->address, 6);
    int rc = br_hash_hmac(w, 32, message, pos+12, hash);
    if (!rc) memcpy(out, hash, 16);
    else clear_bytes(out, 16);
    clear_bytes(message, sizeof message);
    clear_bytes(hash, sizeof hash);
    return rc ? -1 : 0;
}

int br_f2_btlk(const uint8_t w[32], const struct br_f23_party *first,
               const struct br_f23_party *second, uint8_t out[16])
{
    return calculate(w, first, second, 0, out);
}

int br_f3_numeric(const uint8_t w[32], const struct br_f23_party *sender,
                  const struct br_f23_party *receiver, uint8_t out[16])
{
    return calculate(w, sender, receiver, 1, out);
}
