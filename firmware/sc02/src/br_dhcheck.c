#include "br_dhcheck.h"
#include "br_p256.h"
#include "br_f23.h"
#include "br_pending.h"
#include <string.h>

static void wipe(void *ptr, size_t n)
{
    volatile uint8_t *p = ptr;
    while (n--) *p++ = 0;
}

static int finish(struct br_dhcheck *x, uint8_t phase)
{
    wipe(x, sizeof *x);
    x->phase = phase;
    return phase == BD_DONE ? 0 : -1;
}

void br_dh_cancel(struct br_dhcheck *x)
{
    if (x) finish(x, BD_CANCELLED);
}

int br_dh_tick(struct br_dhcheck *x, uint64_t now)
{
    if (!x) return BD_INVALID;
    if (x->epoch && now >= x->deadline) finish(x, BD_TIMEOUT);
    return x->phase;
}

static void offer_check(struct br_dhcheck *x)
{
    x->phase = BD_SEND_CHECK;
    x->tx.kind = BD_CHECK;
    memcpy(x->tx.value, x->own, 16);
    wipe(x->own, 16);
}

static void party(struct br_f23_party *p, const struct br_identity *who,
                  const uint8_t nonce[16])
{
    memcpy(p->address, who->address, 6);
    memcpy(p->nonce, nonce, 16);
    p->auth = who->auth;
    p->oob = who->oob;
    p->io = who->io;
}

int br_dh_start_pending(struct br_dhcheck *x, struct br_compare *c, const struct br_exchange *key,
                const uint8_t scalar[32], const struct br_identity *local,
                const struct br_identity *peer, uint64_t now,
                struct br_link_inputs *inputs)
{
    if (!x) return -1;
    wipe(x, sizeof *x);
    int state = br_compare_tick(c, now);
    if (state == BC_EXPIRED) return finish(x, BD_TIMEOUT);
    if (state != BC_LOCAL_OK) return finish(x, BD_INVALID);
    uint8_t remote[64], pub[64], shared[32];
    struct br_f23_party me, other;
    int rc = -1;
    if (!key || !local || !peer || !scalar || !c->epoch || c->epoch != key->epoch ||
        br_exchange_peer(key, remote) || !memcmp(local->address, peer->address, 6) ||
        memcmp(c->ax, key->first ? key->local : remote, 32) ||
        memcmp(c->bx, key->first ? remote : key->local, 32) ||
        br_p256_public(scalar, 32, pub) || memcmp(pub, key->local, 64) ||
        br_p256_shared(scalar, 32, remote, 64, shared)) goto cleanup;
    party(&me, local, key->first ? c->na : c->nb);
    party(&other, peer, key->first ? c->nb : c->na);
    if (br_f3_numeric(shared, &me, &other, x->own) ||
        br_f3_numeric(shared, &other, &me, x->expected)) goto cleanup;
    if (inputs) {
        memcpy(inputs->shared, shared, 32);
        memcpy(inputs->local_nonce, me.nonce, 16);
        memcpy(inputs->peer_nonce, other.nonce, 16);
    }
    x->epoch = c->epoch;
    x->deadline = c->deadline;
    x->first = key->first;
    if (x->first) offer_check(x);
    else x->phase = BD_WAIT_CHECK;
    rc = 0;
cleanup:
    wipe(shared, sizeof shared);
    wipe(&me, sizeof me);
    wipe(&other, sizeof other);
    br_compare_cancel(c);
    return rc ? finish(x, BD_INVALID) : 0;
}

int br_dh_sent(struct br_dhcheck *x, uint32_t epoch, unsigned kind, uint64_t now)
{
    br_dh_tick(x, now);
    if (!x || !epoch || epoch != x->epoch || !kind || kind != x->tx.kind) return -1;
    wipe(&x->tx, sizeof x->tx);
    if (x->phase == BD_SEND_CHECK) x->phase = BD_WAIT_ACK;
    else if (x->phase != BD_SEND_ACK) return finish(x, BD_INVALID);
    else if (x->first) return finish(x, BD_DONE);
    else offer_check(x);
    return 0;
}

int br_dh_receive(struct br_dhcheck *x, uint32_t epoch, unsigned kind,
                  const uint8_t *value, size_t len, uint64_t now)
{
    br_dh_tick(x, now);
    if (!x || !epoch || epoch != x->epoch) return -1;
    if (kind == BD_REFUSE && !len) return finish(x, BD_REFUSED);
    if (kind == BD_ACK && !len && x->phase == BD_WAIT_ACK) {
        if (!x->first) return finish(x, BD_DONE);
        x->phase = BD_WAIT_CHECK;
        return 0;
    }
    if (kind != BD_CHECK || x->phase != BD_WAIT_CHECK || !value || len != 16)
        return finish(x, BD_INVALID);
    volatile unsigned diff = 0;
    for (unsigned i = 0; i < 16; ++i) diff |= x->expected[i] ^ value[i];
    if (diff) return finish(x, BD_MISMATCH);
    wipe(x->expected, 16);
    x->phase = BD_SEND_ACK;
    x->tx.kind = BD_ACK;
    return 0;
}

int br_dh_start(struct br_dhcheck *x, struct br_compare *c, const struct br_exchange *key,
                const uint8_t scalar[32], const struct br_identity *local,
                const struct br_identity *peer, uint64_t now)
{
    return br_dh_start_pending(x, c, key, scalar, local, peer, now, NULL);
}
