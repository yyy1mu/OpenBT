#include "br_pages.h"
#include <string.h>

enum { FEATURES_REQ=39, FEATURES_RES=40, ESCAPE=127, REQ_EXT=3, RES_EXT=4 };

void br_pages_clear(struct br_pages *s)
{
    if (s) memset(s, 0, sizeof *s);
}

int br_pages_open(struct br_pages *s, uint32_t epoch, unsigned role,
                  const uint8_t local[6], const uint8_t peer[6])
{
    if (!s || s->epoch || !epoch || !local || !peer || !memcmp(local, peer, 6) ||
        (role != BR_LINK_CENTRAL && role != BR_LINK_PERIPHERAL)) return -1;
    br_pages_clear(s);
    s->epoch = epoch;
    s->role = role;
    memcpy(s->address[0], local, 6);
    memcpy(s->address[1], peer, 6);
    return 0;
}

static int record(struct br_pages *s, unsigned side, const uint8_t *p, size_t len)
{
    if (!p || (len != 10 && len != 13) || (p[0] & 3) != 3 || (p[0] >> 3) != len-1)
        return -1;
    unsigned op = p[1] >> 1, tid = p[1] & 1;
    unsigned ext = op == ESCAPE, page = 0, response;
    struct br_page_set *set = s->side + side;
    const uint8_t *mask = p+2;
    if (ext) {
        if (len != 13 || !(s->seen & 1) || (p[2] != REQ_EXT && p[2] != RES_EXT) ||
            !(s->side[0].mask[0][7] & s->side[1].mask[0][7] & 0x80)) return -1;
        response = p[2] == RES_EXT;
        page = p[3];
        mask = p+5;
        if (set->have_maximum && set->maximum != p[4]) return -1;
        set->maximum = p[4];
        set->have_maximum = 1;
        if (page > set->maximum && memcmp(mask, (uint8_t[8]){0}, 8)) return -1;
    } else {
        if (len != 10 || (op != FEATURES_REQ && op != FEATURES_RES)) return -1;
        response = op == FEATURES_RES;
    }
    unsigned initiator = side ^ response;
    if (tid != (initiator ^ (s->role == BR_LINK_PERIPHERAL))) return -1;
    if (response) {
        if (s->pending[initiator] != 1+ext || s->requested[initiator] != page) return -1;
        s->pending[initiator] = 0;
    } else {
        if (s->pending[initiator]) return -1;
        s->pending[initiator] = 1+ext;
        s->requested[initiator] = page;
    }
    if (page < 3) {
        if ((set->observed & (1u << page)) && memcmp(set->mask[page], mask, 8)) return -1;
        set->observed |= 1u << page;
        memcpy(set->mask[page], mask, 8);
        if (response) s->seen |= 1u << page;
    }
    return 0;
}

int br_pages_record(struct br_pages *s, uint32_t epoch, unsigned direction,
                    const uint8_t *dm1, size_t len)
{
    if (!s || !epoch || epoch != s->epoch) return -1;
    if ((direction != BR_PAGE_TX && direction != BR_PAGE_RX) ||
        record(s, direction == BR_PAGE_RX, dm1, len)) {
        br_pages_clear(s);
        return -1;
    }
    return 0;
}

unsigned br_pages_flags(const struct br_pages *s, uint32_t epoch)
{
    if (!s || !epoch || s->epoch != epoch || s->seen != 7 || s->pending[0] || s->pending[1])
        return 0;
    unsigned flags = 0;
    for (unsigned i=0; i<2; ++i) {
        const struct br_page_set *set = s->side+i;
        const uint8_t *base = set->mask[0];
        if (!set->have_maximum || set->maximum < 2 || !(base[0] & 4) || (base[4] & 0x20) ||
            !(base[5] & 4) || (base[6] & 0x18) != 0x18 || !(base[7] & 0x80)) return 0;
        if ((set->mask[2][1] & 3) != 3) return 0;
        flags |= i ? BR_SC_PEER_CONTROLLER : BR_SC_LOCAL_CONTROLLER;
        if ((set->mask[1][0] & 9) == 9) flags |= i ? BR_SC_PEER_HOST : BR_SC_LOCAL_HOST;
    }
    return flags;
}

int br_pages_io(const struct br_pages *s, struct br_io *io, const struct br_identity *local,
                unsigned first, uint32_t epoch, uint64_t now, uint64_t deadline)
{
    if (!s || !local || memcmp(s->address[0], local->address, 6)) return -1;
    return br_io_begin(io, local, s->address[1], first, s->role, br_pages_flags(s, epoch),
                       epoch, now, deadline);
}
