#ifndef BR_PAGES_H
#define BR_PAGES_H
#include "br_io.h"

enum { BR_PAGE_TX=1, BR_PAGE_RX=2 };
struct br_page_set {
    uint8_t mask[3][8];
    uint8_t maximum, have_maximum, observed;
};
struct br_pages {
    struct br_page_set side[2];
    uint8_t address[2][6];
    uint32_t epoch;
    unsigned role;
    uint8_t seen, pending[2], requested[2];
};

/* One zero-initialized, serialized snapshot per pairing attempt. Route only
 * feature transactions, including the ACL-C header, after TX delivery or RX
 * deduplication. Invalidate on link loss, role change or transaction timeout. */
int br_pages_open(struct br_pages *s, uint32_t epoch, unsigned role,
                  const uint8_t local[6], const uint8_t peer[6]);
void br_pages_clear(struct br_pages *s);
int br_pages_record(struct br_pages *s, uint32_t epoch, unsigned direction,
                    const uint8_t *dm1, size_t len);
unsigned br_pages_flags(const struct br_pages *s, uint32_t epoch);
int br_pages_io(const struct br_pages *s, struct br_io *io, const struct br_identity *local,
                unsigned first, uint32_t epoch, uint64_t now, uint64_t deadline);
#endif
