#include "br_ssp_lmp.h"
#include "mbedtls/platform_util.h"
#include <string.h>

enum { WAIT_CHECK=1, ACCEPT=3, REJECT=4, CONFIRM=63, NUMBER=64, CHECK=65,
       ESCAPE=127, NUMERIC_FAILED=27, AUTH_FAILURE=5 };

int br_ssp_lmp_start(struct br_ssp_lmp *s, const struct br_identity *local,
                     const struct br_identity *peer, unsigned first, unsigned role,
                     uint32_t epoch, uint64_t now, uint64_t deadline,
                     br_random_read draw, void *source, br_link_consumer consume, void *ctx)
{
    if (!s || s->attempt.epoch || s->failure) return -1;
    unsigned tid = first ^ (role == BR_LINK_CENTRAL);
    if (br_attempt_start_link(&s->attempt, local, peer, first, tid, epoch, now, deadline,
                              draw, source, role, consume, ctx)) return -1;
    s->epoch = epoch;
    s->deadline = deadline;
    s->first = first;
    s->tid = tid;
    return 0;
}

void br_ssp_lmp_tick(struct br_ssp_lmp *s, uint64_t now)
{
    if (!s) return;
    br_attempt_tick(&s->attempt, now);
    if (now >= s->deadline) s->failure = 0;
}

int br_ssp_lmp_cancel(struct br_ssp_lmp *s, uint32_t epoch)
{
    if (!s || !epoch || epoch != s->epoch) return -1;
    if (!s->failure) return br_attempt_cancel(&s->attempt, epoch);
    s->failure = 0;
    return 0;
}

static void reverse128(uint8_t *dst, const uint8_t *src)
{
    for (unsigned i = 0; i < 16; ++i) dst[i] = src[15-i];
}

int br_ssp_lmp_peek(struct br_ssp_lmp *s, struct br_offer *out, uint64_t now)
{
    if (!out) return -1;
    memset(out, 0, sizeof *out);
    if (!s) return -1;
    br_ssp_lmp_tick(s, now);
    struct br_attempt *a = &s->attempt;
    if (a->state == BA_PUBLIC && a->key.tx.len) {
        *out = a->key.tx;
        return 1;
    }
    unsigned op, kind;
    const uint8_t *value = NULL;
    if (s->failure) {
        if (s->failure == WAIT_CHECK) return 0;
        op = s->failure == ESCAPE ? ESCAPE : REJECT;
        out->data[1] = op == ESCAPE ? NUMERIC_FAILED : s->failure;
        out->len = op == ESCAPE ? 2 : 3;
        if (op == REJECT) out->data[2] = AUTH_FAILURE;
        kind = s->failure;
    } else if (a->state == BA_COMPARE && a->cmp.tx.kind) {
        kind = a->cmp.tx.kind;
        op = kind == BC_ACK ? ACCEPT : kind == BC_COMMIT ? CONFIRM : NUMBER;
        out->data[1] = NUMBER;
        value = a->cmp.tx.data;
    } else if (a->state == BA_CHECK && a->auth.dh.tx.kind) {
        kind = a->auth.dh.tx.kind;
        op = kind == BD_ACK ? ACCEPT : CHECK;
        out->data[1] = CHECK;
        value = a->auth.dh.tx.value;
    } else return 0;
    out->data[0] = (op << 1) | s->tid;
    if (value) {
        out->len = op == ACCEPT ? 2 : 17;
        if (op != ACCEPT) reverse128(out->data+1, value);
    }
    out->token = ((uint64_t)s->epoch << 32) | ((unsigned)a->state << 8) | kind;
    return 1;
}

int br_ssp_lmp_delivered(struct br_ssp_lmp *s, uint64_t token, uint64_t now)
{
    struct br_offer p;
    if (br_ssp_lmp_peek(s, &p, now) != 1) return -1;
    uint64_t expected = p.token;
    mbedtls_platform_zeroize(&p, sizeof p);
    if (token != expected) return -1;
    if (s->failure) {
        s->failure = 0;
        return 0;
    }
    unsigned channel = s->attempt.state;
    return br_attempt_sent(&s->attempt, s->epoch, channel,
                           channel == BA_PUBLIC ? token : token & 255, now);
}

static int invalid(struct br_ssp_lmp *s)
{
    mbedtls_platform_zeroize(&s->attempt, sizeof s->attempt);
    s->attempt.state = BA_INVALID;
    return -1;
}

int br_ssp_lmp_receive(struct br_ssp_lmp *s, uint32_t epoch, const uint8_t *pdu,
                       size_t len, uint64_t now)
{
    br_ssp_lmp_tick(s, now);
    if (!s || !epoch || epoch != s->epoch) return -1;
    struct br_attempt *a = &s->attempt;
    if (!pdu || !len) return a->epoch ? invalid(s) : -1;
    if ((pdu[0]&1) != s->tid) return -1;
    unsigned op = pdu[0] >> 1;
    if (s->failure == WAIT_CHECK) {
        if (op == CHECK && len == 17) s->failure = CHECK;
        else if (op == ESCAPE && len == 2 && pdu[1] == NUMERIC_FAILED) s->failure = 0;
        return -1;
    }
    if (!a->epoch) return -1;
    if (a->state == BA_PUBLIC)
        return br_attempt_receive(a, epoch, BA_PUBLIC, 0, pdu, len, now);
    unsigned channel = a->state == BA_COMPARE ? BA_COMPARE : BA_CHECK;
    unsigned kind;
    size_t size = 0;
    uint8_t value[16];
    if (op == ACCEPT || op == REJECT) {
        unsigned expected = channel == BA_COMPARE ? NUMBER : CHECK;
        int waiting = channel == BA_COMPARE ?
            (a->cmp.phase == BC_WAIT_ACK_A || a->cmp.phase == BC_WAIT_ACK_B) :
            a->auth.dh.phase == BD_WAIT_ACK;
        if (!waiting || len != (op == ACCEPT ? 2u : 3u) || pdu[1] != expected ||
            (op == REJECT && !pdu[2])) return invalid(s);
        if (channel == BA_COMPARE) kind = op == ACCEPT ? BC_ACK : BC_REFUSE;
        else kind = op == ACCEPT ? BD_ACK : BD_REFUSE;
    } else if (op == ESCAPE && len == 2 && pdu[1] == NUMERIC_FAILED && !s->first &&
               ((a->state == BA_PROMPT && !a->auth.held) || a->auth.dh.phase == BD_WAIT_CHECK)) {
        kind = BD_REFUSE;
    } else {
        if (len != 17) return invalid(s);
        if (channel == BA_COMPARE && op == CONFIRM) kind = BC_COMMIT;
        else if (channel == BA_COMPARE && op == NUMBER) kind = BC_NUMBER;
        else if (channel == BA_CHECK && op == CHECK) kind = BD_CHECK;
        else return invalid(s);
        reverse128(value, pdu+1);
        size = 16;
    }
    int rc = br_attempt_receive(a, epoch, channel, kind, size ? value : NULL, size, now);
    mbedtls_platform_zeroize(value, sizeof value);
    if (a->state == BA_MISMATCH) s->failure = op;
    return rc;
}

int br_ssp_lmp_decide(struct br_ssp_lmp *s, uint32_t epoch, unsigned agree, uint64_t now)
{
    if (!s || !epoch || epoch != s->epoch) return -1;
    br_ssp_lmp_tick(s, now);
    if (s->attempt.state != BA_PROMPT) return -1;
    unsigned held = s->attempt.auth.held;
    int rc = br_attempt_decide(&s->attempt, epoch, agree, now);
    if (!rc && !agree) s->failure = s->first ? ESCAPE : held ? CHECK : WAIT_CHECK;
    if (s->attempt.state == BA_MISMATCH) s->failure = CHECK;
    return rc;
}
