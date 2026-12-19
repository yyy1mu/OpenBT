#include "br_io.h"
#include <string.h>

enum { EXT=127, NOT_ACCEPTED=2, REQ=25, RES=26, INVALID=0x1e, POLICY=0x18, COLLISION=0x23 };

static int valid(const struct br_identity *p)
{
    return p && p->io <= 3 && p->auth <= 5 && p->oob <= 1;
}

unsigned br_io_model(const struct br_identity *a, const struct br_identity *b)
{
    if (!valid(a) || !valid(b)) return IO_INVALID;
    if (a->oob || b->oob) return IO_OOB;
    if (!((a->auth | b->auth) & 1)) return IO_UNAUTH;
    if (a->io == 1 && b->io == 1) return IO_NUMERIC;
    if ((a->io == 2 || b->io == 2) && a->io != 3 && b->io != 3) return IO_PASSKEY;
    return IO_UNAUTH;
}

static void stop(struct br_io *s, unsigned phase, unsigned reason)
{
    memset(s, 0, sizeof *s);
    s->phase = phase;
    s->reason = reason;
}

static void offer(struct br_io *s, unsigned phase, unsigned tid, unsigned op, unsigned reason)
{
    struct br_offer *p = &s->tx;
    memset(p, 0, sizeof *p);
    p->token = ((uint64_t)s->epoch << 32) | 0x80000000u | ++s->serial;
    p->len = 5;
    p->data[0] = (EXT << 1) | tid;
    p->data[1] = reason ? NOT_ACCEPTED : op;
    p->data[2] = reason ? EXT : s->local.io;
    p->data[3] = reason ? op : s->local.oob;
    p->data[4] = reason ? reason : s->local.auth;
    s->reason = reason;
    s->phase = phase;
}

int br_io_begin(struct br_io *s, const struct br_identity *local, const uint8_t peer[6],
                unsigned first, unsigned role, unsigned features,
                uint32_t epoch, uint64_t now, uint64_t deadline)
{
    if (!s || s->epoch || !valid(local) || !peer || !memcmp(local->address, peer, 6) ||
        first > 1 || !epoch || deadline <= now || features != BR_SC_BOTH ||
        (role != BR_LINK_CENTRAL && role != BR_LINK_PERIPHERAL) ||
        local->io != 1 || local->oob) return -1;
    memset(s, 0, sizeof *s);
    s->local = *local;
    memcpy(s->peer.address, peer, 6);
    s->epoch = epoch;
    s->deadline = deadline;
    s->role = role;
    s->first = first;
    if (first) offer(s, IO_SEND_REQ, role == BR_LINK_PERIPHERAL, REQ, 0);
    else s->phase = IO_WAIT_REQ;
    return 0;
}

void br_io_tick(struct br_io *s, uint64_t now)
{
    if (s && s->epoch && now >= s->deadline) stop(s, IO_TIMEOUT, 0);
}

int br_io_cancel(struct br_io *s, uint32_t epoch)
{
    if (!s || !epoch || epoch != s->epoch) return -1;
    stop(s, IO_CANCELLED, 0);
    return 0;
}

int br_io_delivered(struct br_io *s, uint64_t token, uint64_t now)
{
    br_io_tick(s, now);
    if (!s || !token || s->tx.token != token) return -1;
    memset(&s->tx, 0, sizeof s->tx);
    switch (s->phase) {
    case IO_SEND_REQ: case IO_COLLISION: s->phase = IO_WAIT_RES; s->reason = 0; break;
    case IO_SEND_RES: s->phase = IO_READY; break;
    case IO_SEND_REJECT: stop(s, IO_DENIED, s->reason); break;
    default: return -1;
    }
    return 0;
}

int br_io_receive(struct br_io *s, uint32_t epoch, const uint8_t *pdu, size_t len, uint64_t now)
{
    br_io_tick(s, now);
    if (!s || !epoch || epoch != s->epoch || !pdu || len < 2 || pdu[0] >> 1 != EXT) return -1;
    unsigned tid = pdu[0] & 1, op = pdu[1];
    unsigned local = s->role == BR_LINK_PERIPHERAL;
    if (op == NOT_ACCEPTED && tid == local && len == 5 && pdu[2] == EXT &&
        pdu[3] == REQ && pdu[4]) {
        if (local && pdu[4] == COLLISION) {
            if (s->phase == IO_WAIT_COLLISION) {
                offer(s, IO_SEND_RES, 0, RES, 0);
                return 0;
            }
            if (s->phase != IO_WAIT_RES) return -1;
            s->first = 0;
            s->phase = IO_WAIT_REQ;
            return 0;
        }
        if (s->phase == IO_WAIT_RES || s->phase == IO_WAIT_COLLISION)
            stop(s, IO_DENIED, pdu[4]);
        return -1;
    }
    int crossed = op == REQ && s->phase == IO_WAIT_RES && tid != local;
    if (!crossed && !(op == REQ && s->phase == IO_WAIT_REQ && tid != local) &&
        !(op == RES && s->phase == IO_WAIT_RES && tid == local)) return -1;
    if (len != 5 || pdu[2] > 3 || pdu[3] > 1 || pdu[4] > 5) {
        offer(s, IO_SEND_REJECT, tid, op, INVALID);
        return -1;
    }
    if (crossed && !local) {
        if (s->collided) return -1;
        s->collided = 1;
        offer(s, IO_COLLISION, tid, REQ, COLLISION);
        return 0;
    }
    if (op == REQ) s->first = 0;
    s->peer.io = pdu[2];
    s->peer.oob = pdu[3];
    s->peer.auth = pdu[4];
    if (br_io_model(&s->local, &s->peer) != IO_NUMERIC) {
        if (op == REQ) offer(s, IO_SEND_REJECT, tid, op, POLICY);
        else stop(s, IO_DENIED, POLICY);
        return -1;
    }
    if (crossed) s->phase = IO_WAIT_COLLISION;
    else if (op == REQ) offer(s, IO_SEND_RES, tid, RES, 0);
    else s->phase = IO_READY;
    return 0;
}

int br_io_handoff(struct br_io *s, struct br_ssp_lmp *lmp, uint32_t epoch, uint64_t now,
                  br_random_read draw, void *source, br_link_consumer consume, void *ctx)
{
    br_io_tick(s, now);
    if (!s || !epoch || s->epoch != epoch || s->phase != IO_READY || !lmp ||
        lmp->attempt.epoch || lmp->failure) return -1;
    int rc = br_ssp_lmp_start(lmp, &s->local, &s->peer, s->first, s->role, epoch, now,
                              s->deadline, draw, source, consume, ctx);
    stop(s, rc ? IO_DENIED : IO_USED, 0);
    return rc;
}
