#include "br_async.h"
#include "br_pending.h"
#include <string.h>

static void wipe(struct br_async *s)
{
    volatile unsigned char *p = (volatile unsigned char *)s;
    for (size_t i = 0; i < sizeof *s; ++i) p[i] = 0;
}

static int stop(struct br_async *s, uint8_t phase)
{
    wipe(s);
    s->dh.phase = phase;
    return -1;
}

void br_async_cancel(struct br_async *s)
{
    if (s) stop(s, BD_CANCELLED);
}

void br_async_tick(struct br_async *s, uint64_t now)
{
    if (!s) return;
    if (s->cmp.epoch) {
        if (br_compare_tick(&s->cmp, now) == BC_EXPIRED) stop(s, BD_TIMEOUT);
    } else {
        br_dh_tick(&s->dh, now);
    }
}

int br_async_open(struct br_async *s, struct br_compare *cmp, struct br_exchange *key,
                  const struct br_identity *local, const struct br_identity *peer,
                  uint64_t now)
{
    if (!s) return -1;
    wipe(s);
    if (!cmp || !key || !local || !peer || !cmp->epoch || cmp->epoch != key->epoch ||
        cmp->phase != BC_PROMPT || key->phase != BX_DONE ||
        !memcmp(local->address, peer->address, 6) ||
        memcmp(cmp->ax, key->first ? key->local : key->peer, 32) ||
        memcmp(cmp->bx, key->first ? key->peer : key->local, 32))
        return stop(s, BD_INVALID);
    s->cmp = *cmp;
    s->key = *key;
    s->local = *local;
    s->peer = *peer;
    if (key->deadline < s->cmp.deadline) s->cmp.deadline = key->deadline;
    br_compare_cancel(cmp);
    br_exchange_cancel(key);
    if (now >= s->cmp.deadline) return stop(s, BD_TIMEOUT);
    return 0;
}

int br_async_display(struct br_async *s, uint32_t epoch, uint64_t now, char digits[7])
{
    if (!digits) return -1;
    memset(digits, 0, 7);
    br_async_tick(s, now);
    if (!s || !epoch || epoch != s->cmp.epoch) return -1;
    if (br_compare_display(&s->cmp, now, digits)) return stop(s, BD_INVALID);
    return 0;
}

int br_async_receive(struct br_async *s, uint32_t epoch, unsigned kind,
                     const uint8_t *value, size_t len, uint64_t now)
{
    if (!s || !epoch) return -1;
    br_async_tick(s, now);
    if (!s->cmp.epoch) return br_dh_receive(&s->dh, epoch, kind, value, len, now);
    if (epoch != s->cmp.epoch) return -1;
    if (kind == BD_REFUSE && !len) return stop(s, BD_REFUSED);
    if (kind != BD_CHECK || s->key.first || s->held || !value || len != sizeof s->buffer)
        return stop(s, BD_INVALID);
    memcpy(s->buffer, value, sizeof s->buffer);
    s->held = 1;
    return 0;
}

int br_async_decide_pending(struct br_async *s, uint32_t epoch, unsigned agree,
                    const uint8_t scalar[32], uint64_t now,
                struct br_link_inputs *inputs)
{
    br_async_tick(s, now);
    if (!s || !epoch || epoch != s->cmp.epoch) return -1;
    if (br_compare_decide(&s->cmp, epoch, agree, now)) return -1;
    if (!agree) {
        stop(s, BD_REFUSED);
        return 0;
    }
    struct br_dhcheck next;
    int rc = br_dh_start_pending(&next, &s->cmp, &s->key, scalar, &s->local, &s->peer,
                                 now, inputs);
    if (!rc && s->held)
        rc = br_dh_receive(&next, epoch, BD_CHECK, s->buffer, sizeof s->buffer, now);
    wipe(s);
    s->dh = next;
    br_dh_cancel(&next);
    return rc;
}

int br_async_decide(struct br_async *s, uint32_t epoch, unsigned agree,
                    const uint8_t scalar[32], uint64_t now)
{
    return br_async_decide_pending(s, epoch, agree, scalar, now, NULL);
}
