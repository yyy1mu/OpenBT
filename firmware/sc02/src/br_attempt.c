#include "br_pending.h"
#include "mbedtls/platform_util.h"
#include <string.h>

static int finish(struct br_attempt *s, uint8_t state, int result)
{
    mbedtls_platform_zeroize(s, sizeof *s);
    s->state = state;
    return result;
}

void br_attempt_tick(struct br_attempt *s, uint64_t now)
{
    if (s && s->epoch && now >= s->deadline) finish(s, BA_TIMEOUT, -1);
}

static int current(struct br_attempt *s, uint32_t epoch, uint64_t now)
{
    br_attempt_tick(s, now);
    return s && epoch && s->epoch == epoch;
}

int br_attempt_cancel(struct br_attempt *s, uint32_t epoch)
{
    if (!s || !epoch || s->epoch != epoch) return -1;
    return finish(s, BA_CANCELLED, 0);
}

int br_attempt_start(struct br_attempt *s, const struct br_identity *local,
                     const struct br_identity *peer, unsigned first, unsigned tid,
                     uint32_t epoch, uint64_t now, uint64_t deadline,
                     br_random_read read_bytes, void *context)
{
    if (!s || s->epoch) return -1;
    if (!local || !peer || !epoch || first > 1 || tid > 1 || now >= deadline ||
        !memcmp(local->address, peer->address, 6)) return finish(s, BA_INVALID, -1);
    if (br_fresh_key(&s->fresh, read_bytes, context)) return finish(s, BA_SOURCE, -1);
    if (br_exchange_start(&s->key, s->fresh.point, first, tid, epoch, now, deadline))
        return finish(s, BA_INVALID, -1);
    mbedtls_platform_zeroize(s->fresh.point, sizeof s->fresh.point);
    s->read_bytes = read_bytes;
    s->source = context;
    s->local = *local;
    s->peer = *peer;
    s->epoch = epoch;
    s->deadline = deadline;
    s->state = BA_PUBLIC;
    return 0;
}

int br_attempt_start_link(struct br_attempt *s, const struct br_identity *local,
                     const struct br_identity *peer, unsigned first, unsigned tid,
                     uint32_t epoch, uint64_t now, uint64_t deadline,
                     br_random_read read_bytes, void *context,
                     unsigned role, br_link_consumer consume, void *link_context)
{
    if (!s || s->epoch) return -1;
    if (!consume || (role != BR_LINK_CENTRAL && role != BR_LINK_PERIPHERAL))
        return finish(s, BA_INVALID, -1);
    if (br_attempt_start(s, local, peer, first, tid, epoch, now, deadline, read_bytes, context))
        return -1;
    s->role = role;
    s->consume = consume;
    s->link_context = link_context;
    return 0;
}

static int public_result(struct br_attempt *s, int rc, uint64_t now)
{
    switch (s->key.phase) {
    case BX_REJECT:
        s->read_bytes = NULL;
        s->source = NULL;
        br_fresh_clear(&s->fresh);
        return rc;
    case BX_REFUSED: return finish(s, BA_REFUSED, rc);
    case BX_INVALID: return finish(s, BA_INVALID, rc);
    case BX_TIMEOUT: return finish(s, BA_TIMEOUT, -1);
    case BX_DONE:
        if (br_fresh_nonce(&s->fresh, s->read_bytes, s->source))
            return finish(s, BA_SOURCE, -1);
        s->read_bytes = NULL;
        s->source = NULL;
        if (br_compare_start(&s->cmp, &s->key, s->fresh.nonce, now, s->deadline))
            return finish(s, BA_INVALID, -1);
        mbedtls_platform_zeroize(s->fresh.nonce, sizeof s->fresh.nonce);
        s->state = BA_COMPARE;
        break;
    }
    return rc;
}

static int compare_result(struct br_attempt *s, int rc, uint64_t now)
{
    switch (s->cmp.phase) {
    case BC_MISMATCH: return finish(s, BA_MISMATCH, -1);
    case BC_REJECTED: return finish(s, BA_REFUSED, -1);
    case BC_INVALID: return finish(s, BA_INVALID, -1);
    case BC_EXPIRED: return finish(s, BA_TIMEOUT, -1);
    case BC_PROMPT:
        if (br_async_open(&s->auth, &s->cmp, &s->key, &s->local, &s->peer, now))
            return finish(s, BA_INVALID, -1);
        s->state = BA_PROMPT;
        break;
    }
    return rc;
}

static int derive(struct br_attempt *s)
{
    struct br_f23_party local = {0}, peer = {0};
    uint8_t link[16];
    memcpy(local.address, s->local.address, 6);
    memcpy(peer.address, s->peer.address, 6);
    memcpy(local.nonce, s->inputs.local_nonce, 16);
    memcpy(peer.nonce, s->inputs.peer_nonce, 16);
    int rc = br_f2_local(s->inputs.shared, s->role, &local, &peer, link);
    mbedtls_platform_zeroize(&local, sizeof local);
    mbedtls_platform_zeroize(&peer, sizeof peer);
    br_link_consumer consume = s->consume;
    void *context = s->link_context;
    uint32_t epoch = s->epoch;
    finish(s, rc ? BA_INVALID : BA_DERIVED, rc);
    if (!rc) consume(context, epoch, link);
    mbedtls_platform_zeroize(link, sizeof link);
    return rc;
}

static int auth_result(struct br_attempt *s, int rc)
{
    if (s->auth.cmp.epoch) return rc;
    if (s->state == BA_PROMPT) br_fresh_clear(&s->fresh);
    switch (s->auth.dh.phase) {
    case BD_DONE:
        if (rc) return finish(s, BA_INVALID, -1);
        return s->consume ? derive(s) : finish(s, BA_CHECKED, 0);
    case BD_REFUSED: return finish(s, BA_REFUSED, rc);
    case BD_TIMEOUT: return finish(s, BA_TIMEOUT, -1);
    case BD_MISMATCH: return finish(s, BA_MISMATCH, -1);
    case BD_SEND_CHECK: case BD_SEND_ACK: case BD_WAIT_CHECK: case BD_WAIT_ACK:
        s->state = BA_CHECK;
        return rc;
    default: return finish(s, BA_INVALID, -1);
    }
}

int br_attempt_sent(struct br_attempt *s, uint32_t epoch, unsigned channel,
                    uint64_t token, uint64_t now)
{
    if (!current(s, epoch, now) || s->state != channel) return -1;
    if (channel == BA_PUBLIC)
        return public_result(s, br_exchange_sent(&s->key, token, now), now);
    if (!token || token > UINT8_MAX) return -1;
    if (channel == BA_COMPARE)
        return compare_result(s, br_compare_sent(&s->cmp, epoch, (unsigned)token, now), now);
    if (channel == BA_CHECK)
        return auth_result(s, br_dh_sent(&s->auth.dh, epoch, (unsigned)token, now));
    return -1;
}

int br_attempt_receive(struct br_attempt *s, uint32_t epoch, unsigned channel,
                       unsigned kind, const uint8_t *data, size_t len, uint64_t now)
{
    if (!current(s, epoch, now)) return -1;
    if (channel == BA_PUBLIC && s->state == BA_PUBLIC && !kind)
        return public_result(s, br_exchange_input(&s->key, data, len, now), now);
    if (channel == BA_COMPARE && s->state == BA_COMPARE)
        return compare_result(s, br_compare_receive(&s->cmp, epoch, kind, data, len, now), now);
    if (channel == BA_CHECK && (s->state == BA_PROMPT || s->state == BA_CHECK))
        return auth_result(s, br_async_receive(&s->auth, epoch, kind, data, len, now));
    return finish(s, BA_INVALID, -1);
}

int br_attempt_display(struct br_attempt *s, uint32_t epoch, uint64_t now, char digits[7])
{
    if (digits) memset(digits, 0, 7);
    if (!current(s, epoch, now) || s->state != BA_PROMPT || !digits) return -1;
    return auth_result(s, br_async_display(&s->auth, epoch, now, digits));
}

int br_attempt_decide(struct br_attempt *s, uint32_t epoch, unsigned agree, uint64_t now)
{
    if (!current(s, epoch, now) || s->state != BA_PROMPT) return -1;
    struct br_link_inputs *inputs = s->consume ? &s->inputs : NULL;
    int rc = br_async_decide_pending(&s->auth, epoch, agree, s->fresh.scalar, now, inputs);
    return auth_result(s, rc);
}
