#include "br_exchange.h"
#include <string.h>

enum { ACCEPTED = 3, NOT_ACCEPTED = 4, HEADER = 61, PAYLOAD = 62,
       AUTH_FAILURE = 0x05, INVALID_PARAMETERS = 0x1e, UNSUPPORTED_VALUE = 0x20, LAST = 4 };

static int stop(struct br_exchange *x, uint8_t phase, uint8_t reason)
{
    memset(x, 0, sizeof *x);
    x->phase = phase;
    x->reason = reason;
    return -1;
}

static int active(const struct br_exchange *x)
{
    return x && x->phase >= BX_SEND && x->phase <= BX_REJECT;
}

void br_exchange_cancel(struct br_exchange *x)
{
    if (x) stop(x, BX_CANCELLED, 0);
}

int br_exchange_tick(struct br_exchange *x, uint64_t now)
{
    if (!x) return BX_INVALID;
    if (active(x) && now >= x->deadline) stop(x, BX_TIMEOUT, 0);
    return x->phase;
}

static void offer(struct br_exchange *x, uint8_t phase, uint8_t len)
{
    x->phase = phase;
    x->tx.len = len;
    x->tx.token = ((uint64_t)x->epoch << 32) | ++x->serial;
}

static int send_chunk(struct br_exchange *x)
{
    size_t n = br_ssp_encode(x->local, x->tid, x->chunk, x->tx.data);
    if (!n) return stop(x, BX_INVALID, 0);
    offer(x, BX_SEND, (uint8_t)n);
    return 0;
}

int br_exchange_start(struct br_exchange *x, const uint8_t local[64], unsigned first,
                      unsigned tid, uint32_t epoch, uint64_t now, uint64_t deadline)
{
    if (!x) return -1;
    memset(x, 0, sizeof *x);
    if (!epoch || first > 1 || now >= deadline || br_ssp_begin(&x->rx, local, tid))
        return stop(x, BX_INVALID, 0);
    x->epoch = epoch;
    x->deadline = deadline;
    x->first = first;
    x->tid = tid;
    memcpy(x->local, local, 64);
    x->phase = BX_RECEIVE;
    return first ? send_chunk(x) : 0;
}

static int advance(struct br_exchange *x, int sending)
{
    if (x->chunk < LAST) {
        ++x->chunk;
    } else if (sending == x->first) {
        x->chunk = 0;
        sending = !sending;
    } else {
        x->phase = BX_DONE;
        return 0;
    }
    if (sending) return send_chunk(x);
    x->phase = BX_RECEIVE;
    return 0;
}

int br_exchange_sent(struct br_exchange *x, uint64_t token, uint64_t now)
{
    if (!x || !x->tx.len || token != x->tx.token) return -1;
    int phase = br_exchange_tick(x, now);
    if (!active(x)) return -1;
    memset(&x->tx, 0, sizeof x->tx);
    if (phase == BX_SEND) {
        x->phase = BX_WAIT;
        return 0;
    }
    if (phase == BX_ACCEPT) return advance(x, 0);
    if (phase == BX_REJECT) {
        stop(x, BX_INVALID, x->reason);
        return 0;
    }
    return stop(x, BX_INVALID, 0);
}

int br_exchange_input(struct br_exchange *x, const uint8_t *pdu, size_t len, uint64_t now)
{
    int phase = br_exchange_tick(x, now);
    if (!active(x)) return -1;
    if (!pdu || !len || (pdu[0] & 1) != x->tid) return stop(x, BX_INVALID, 0);
    unsigned op = pdu[0] >> 1;
    unsigned expected = x->chunk ? PAYLOAD : HEADER;
    if (phase == BX_WAIT) {
        if (len < 2 || pdu[1] != expected) return stop(x, BX_INVALID, 0);
        if (op == NOT_ACCEPTED && len == 3 && pdu[2]) return stop(x, BX_REFUSED, pdu[2]);
        if (op != ACCEPTED || len != 2) return stop(x, BX_INVALID, 0);
        return advance(x, 1);
    }
    if (phase != BX_RECEIVE || op != expected) return stop(x, BX_INVALID, 0);
    int result = br_ssp_feed_detail(&x->rx, pdu, len, x->peer);
    x->tx.data[1] = expected;
    if (result != (x->chunk == LAST ? BR_SSP_READY : BR_SSP_MORE)) {
        x->tx.data[0] = (NOT_ACCEPTED << 1) | x->tid;
        switch (result) {
        case BR_SSP_INVALID_KEY: x->reason = AUTH_FAILURE; break;
        case BR_SSP_UNSUPPORTED: x->reason = UNSUPPORTED_VALUE; break;
        default: x->reason = INVALID_PARAMETERS; break;
        }
        x->tx.data[2] = x->reason;
        offer(x, BX_REJECT, 3);
    } else {
        x->tx.data[0] = (ACCEPTED << 1) | x->tid;
        offer(x, BX_ACCEPT, 2);
    }
    return 0;
}

int br_exchange_peer(const struct br_exchange *x, uint8_t peer[64])
{
    if (!peer) return -1;
    if (!x || x->phase != BX_DONE) {
        memset(peer, 0, 64);
        return -1;
    }
    memcpy(peer, x->peer, 64);
    return 0;
}
