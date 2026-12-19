#include "br_sc_auth.h"
#include "mbedtls/platform_util.h"
#include <string.h>

enum { AU_RAND = 11, SRES = 12 };
enum { FIRST_RAND, SECOND_RAND, PERIPHERAL_SRES, CENTRAL_SRES, COMPLETE,
       REJECT_TX, WAIT_REJECT, RETRY_RAND };
static const uint8_t collision[] = { (4 << 1) | 1, AU_RAND, 0x23 };

static int fail(struct br_sc_session *s)
{
    mbedtls_platform_zeroize(s, sizeof *s);
    return -1;
}

void br_sc_tick(struct br_sc_session *s, uint64_t now)
{
    if (s && s->epoch && now >= s->deadline) fail(s);
}

int br_sc_cancel(struct br_sc_session *s, uint32_t epoch)
{
    if (!s || !epoch || epoch != s->epoch) return -1;
    mbedtls_platform_zeroize(s, sizeof *s);
    return 0;
}

int br_sc_begin(struct br_sc_session *s, uint32_t epoch, unsigned role, unsigned first,
                const uint8_t link[16], const uint8_t local[6], const uint8_t peer[6],
                uint64_t now, uint64_t deadline, br_random_read draw, void *context)
{
    if (!s || s->epoch) return -1;
    if (!epoch || first > 1 || now >= deadline || !draw || !local || !peer ||
        !memcmp(local, peer, 6) || br_sc_h4(link, role, local, peer, s->device) ||
        draw(context, s->challenge, sizeof s->challenge) != 16) return fail(s);
    s->epoch = epoch;
    s->deadline = deadline;
    s->role = role;
    s->tid = first ^ (role == BR_LINK_CENTRAL);
    s->crossed = 0;
    s->step = FIRST_RAND;
    s->offered = 0;
    return 0;
}

static int transmitting(const struct br_sc_session *s)
{
    if (s->step >= COMPLETE) return s->step == REJECT_TX;
    /* Core 5.4 Vol 2 Part C sequences 33 and 34 always put SRES_P first. */
    unsigned peripheral = s->step < PERIPHERAL_SRES ? s->tid ^ s->step : s->step == PERIPHERAL_SRES;
    return peripheral == (s->role == BR_LINK_PERIPHERAL);
}

static void reverse_bytes(uint8_t *dst, const uint8_t *src, size_t n)
{
    for (size_t i = 0; i < n; ++i) dst[i] = src[n-1-i];
}

static uint64_t ticket(const struct br_sc_session *s)
{
    return ((uint64_t)s->epoch << 32) | (0x53430000u + s->step);
}

int br_sc_peek(struct br_sc_session *s, struct br_offer *out, uint64_t now)
{
    br_sc_tick(s, now);
    if (!out) return -1;
    memset(out, 0, sizeof *out);
    if (!s || !s->epoch) return -1;
    if (s->step == COMPLETE || !transmitting(s)) return 0;
    int rand = s->step < PERIPHERAL_SRES;
    s->offered = 1;
    out->token = ticket(s);
    if (s->step == REJECT_TX) {
        memcpy(out->data, collision, sizeof collision);
        out->len = sizeof collision;
        return 1;
    }
    out->data[0] = ((rand ? AU_RAND : SRES) << 1) | s->tid;
    out->len = rand ? 17 : 5;
    reverse_bytes(out->data + 1, rand ? s->challenge : s->pending.local_sres, out->len - 1);
    return 1;
}

static void advance(struct br_sc_session *s)
{
    s->offered = 0;
    if (s->step == REJECT_TX) {
        s->step = SECOND_RAND;
        return;
    }
    ++s->step;
    if (s->step == PERIPHERAL_SRES) mbedtls_platform_zeroize(s->challenge, sizeof s->challenge);
    if (s->step == COMPLETE) {
        mbedtls_platform_zeroize(s->pending.local_sres, sizeof s->pending.local_sres);
        mbedtls_platform_zeroize(s->pending.peer_sres, sizeof s->pending.peer_sres);
    }
}

int br_sc_delivered(struct br_sc_session *s, uint64_t token, uint64_t now)
{
    br_sc_tick(s, now);
    if (!s || !s->epoch || !s->offered || s->step == COMPLETE ||
        !transmitting(s) || token != ticket(s)) return -1;
    advance(s);
    return 0;
}

int br_sc_retry(struct br_sc_session *s, uint32_t epoch, uint64_t now,
                br_random_read draw, void *context)
{
    br_sc_tick(s, now);
    if (!s || !epoch || s->epoch != epoch || s->step != RETRY_RAND) return -1;
    uint8_t fresh[16];
    int rc = !draw || draw(context, fresh, sizeof fresh) != 16 ||
             !memcmp(fresh, s->challenge, sizeof fresh) ||
             br_sc_h5(s->device, s->role, fresh, s->central_rand, &s->pending);
    if (!rc) memcpy(s->challenge, fresh, sizeof fresh);
    mbedtls_platform_zeroize(fresh, sizeof fresh);
    if (rc) return fail(s);
    mbedtls_platform_zeroize(s->central_rand, sizeof s->central_rand);
    mbedtls_platform_zeroize(s->device, sizeof s->device);
    s->tid = 0;
    s->step = SECOND_RAND;
    return 0;
}

int br_sc_receive(struct br_sc_session *s, uint32_t epoch, const uint8_t *pdu,
                  size_t len, uint64_t now)
{
    br_sc_tick(s, now);
    if (!s || !epoch || s->epoch != epoch || s->step == COMPLETE) return -1;
    int rand = s->step < PERIPHERAL_SRES;
    if (!pdu || transmitting(s)) return fail(s);
    if (s->step == WAIT_REJECT) {
        if (len != sizeof collision || memcmp(pdu, collision, len)) return fail(s);
        s->step = RETRY_RAND;
        return BR_SC_REDRAW;
    }
    if (s->step == RETRY_RAND) return fail(s);
    if (s->step == SECOND_RAND && !s->crossed && len == 17 &&
        pdu[0] == ((AU_RAND << 1) | (s->tid ^ 1))) {
        s->crossed = 1;
        if (s->role == BR_LINK_CENTRAL) {
            s->step = REJECT_TX;
        } else {
            reverse_bytes(s->central_rand, pdu + 1, sizeof s->central_rand);
            s->step = WAIT_REJECT;
        }
        return 0;
    }
    if (len != (rand ? 17u : 5u) ||
        pdu[0] != (((rand ? AU_RAND : SRES) << 1) | s->tid)) return fail(s);
    if (rand) {
        uint8_t remote[16];
        reverse_bytes(remote, pdu + 1, sizeof remote);
        int rc = br_sc_h5(s->device, s->role, s->challenge, remote, &s->pending);
        mbedtls_platform_zeroize(remote, sizeof remote);
        mbedtls_platform_zeroize(s->device, sizeof s->device);
        if (rc) return fail(s);
    } else {
        volatile unsigned diff = 0;
        for (unsigned i = 0; i < 4; ++i) diff |= pdu[i+1] ^ s->pending.peer_sres[3-i];
        if (diff) return fail(s);
    }
    advance(s);
    return 0;
}

int br_sc_ready(const struct br_sc_session *s, uint32_t epoch)
{
    return s && epoch && s->epoch == epoch && s->step == COMPLETE;
}

int br_sc_take(struct br_sc_session *s, uint32_t epoch, uint8_t aco[8], uint64_t now)
{
    br_sc_tick(s, now);
    if (!aco) return -1;
    if (!br_sc_ready(s,epoch)) {
        mbedtls_platform_zeroize(aco, 8);
        return -1;
    }
    memcpy(aco, s->pending.aco, 8);
    mbedtls_platform_zeroize(s, sizeof *s);
    return 0;
}
