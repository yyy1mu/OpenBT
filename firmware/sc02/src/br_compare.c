#include "br_compare.h"
#include "br_numeric.h"
#include <string.h>

static void wipe(void *p, size_t n)
{
    volatile unsigned char *b = p;
    while (n--) *b++ = 0;
}

static int end(struct br_compare *c, uint8_t phase)
{
    wipe(c, sizeof *c);
    c->phase = phase;
    return -1;
}

void br_compare_cancel(struct br_compare *c)
{
    if (c) end(c, BC_CANCELLED);
}

int br_compare_tick(struct br_compare *c, uint64_t now)
{
    if (!c) return BC_INVALID;
    if (c->epoch && now >= c->deadline) end(c, BC_EXPIRED);
    return c->phase;
}

static int current(struct br_compare *c, uint32_t epoch, uint64_t now)
{
    br_compare_tick(c, now);
    return c && epoch && c->epoch == epoch;
}

static int offer(struct br_compare *c, uint8_t phase, uint8_t kind, const uint8_t *value)
{
    c->phase = phase;
    c->tx.kind = kind;
    if (value) memcpy(c->tx.data, value, 16);
    return 0;
}

int br_compare_start(struct br_compare *c, const struct br_exchange *key,
                     const uint8_t nonce[16], uint64_t now, uint64_t deadline)
{
    uint8_t peer[64];
    if (!c) return -1;
    wipe(c, sizeof *c);
    if (!nonce || now >= deadline || br_exchange_peer(key, peer) || !key->epoch)
        return end(c, BC_INVALID);
    c->epoch = key->epoch;
    c->deadline = deadline;
    memcpy(c->ax, key->first ? key->local : peer, 32);
    memcpy(c->bx, key->first ? peer : key->local, 32);
    if (key->first) {
        memcpy(c->na, nonce, 16);
        c->phase = BC_WAIT_COMMIT;
        return 0;
    }
    memcpy(c->nb, nonce, 16);
    if (br_numeric_confirm(c->bx, c->ax, c->nb, c->commit)) return end(c, BC_INVALID);
    return offer(c, BC_SEND_COMMIT, BC_COMMIT, c->commit);
}

int br_compare_sent(struct br_compare *c, uint32_t epoch, unsigned kind, uint64_t now)
{
    if (!current(c, epoch, now) || !kind || kind != c->tx.kind) return -1;
    wipe(&c->tx, sizeof c->tx);
    switch (c->phase) {
    case BC_SEND_COMMIT: c->phase = BC_WAIT_NA; break;
    case BC_SEND_NA: c->phase = BC_WAIT_ACK_A; break;
    case BC_SEND_ACK_A: return offer(c, BC_SEND_NB, BC_NUMBER, c->nb);
    case BC_SEND_NB: c->phase = BC_WAIT_ACK_B; break;
    case BC_SEND_ACK_B: c->phase = BC_PROMPT; break;
    default: return end(c, BC_INVALID);
    }
    return 0;
}

static int verify_commit(struct br_compare *c)
{
    uint8_t expected[16];
    int rc = br_numeric_confirm(c->bx, c->ax, c->nb, expected);
    volatile unsigned diff = 0;
    for (unsigned i = 0; i < 16; ++i) diff |= expected[i] ^ c->commit[i];
    wipe(expected, sizeof expected);
    return !rc && !diff;
}

int br_compare_receive(struct br_compare *c, uint32_t epoch, unsigned kind,
                       const uint8_t *data, size_t len, uint64_t now)
{
    if (!current(c, epoch, now)) return -1;
    if (kind == BC_REFUSE && !len) return end(c, BC_REJECTED);
    if (kind == BC_ACK && !len) {
        if (c->phase == BC_WAIT_ACK_A) c->phase = BC_WAIT_NB;
        else if (c->phase == BC_WAIT_ACK_B) c->phase = BC_PROMPT;
        else return end(c, BC_INVALID);
        return 0;
    }
    if (!data || len != 16) return end(c, BC_INVALID);
    if (kind == BC_COMMIT && c->phase == BC_WAIT_COMMIT) {
        memcpy(c->commit, data, 16);
        return offer(c, BC_SEND_NA, BC_NUMBER, c->na);
    }
    if (kind == BC_NUMBER && c->phase == BC_WAIT_NA) {
        memcpy(c->na, data, 16);
        return offer(c, BC_SEND_ACK_A, BC_ACK, NULL);
    }
    if (kind == BC_NUMBER && c->phase == BC_WAIT_NB) {
        memcpy(c->nb, data, 16);
        if (!verify_commit(c)) return end(c, BC_MISMATCH);
        return offer(c, BC_SEND_ACK_B, BC_ACK, NULL);
    }
    return end(c, BC_INVALID);
}

int br_compare_display(struct br_compare *c, uint64_t now, char digits[7])
{
    if (!digits) return -1;
    memset(digits, 0, 7);
    if (br_compare_tick(c, now) != BC_PROMPT) return -1;
    uint32_t raw;
    if (br_numeric_g(c->ax, c->bx, c->na, c->nb, &raw)) return end(c, BC_INVALID);
    uint32_t n = br_numeric_digits(raw);
    for (int i = 5; i >= 0; --i) {
        digits[i] = (char)('0' + n % 10);
        n /= 10;
    }
    c->digits_read = 1;
    return 0;
}

int br_compare_decide(struct br_compare *c, uint32_t epoch, unsigned agree, uint64_t now)
{
    if (!current(c, epoch, now) || c->phase != BC_PROMPT || agree > 1) return -1;
    if (agree && !c->digits_read) return -1;
    if (agree) c->phase = BC_LOCAL_OK;
    else end(c, BC_REJECTED);
    return 0;
}
