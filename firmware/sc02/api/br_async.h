#ifndef BR_ASYNC_H
#define BR_ASYNC_H

#include "br_dhcheck.h"

/* A single owner serializes UI, timeout and in-order, deduplicated link events.
 * Opening moves a completed exchange and pending prompt into this context.
 * Only dh.tx is eligible for transmission. Report delivery with br_dh_sent. */
struct br_async {
    struct br_dhcheck dh;
    struct br_compare cmp;
    struct br_exchange key;
    struct br_identity local, peer;
    uint8_t buffer[16];
    uint8_t held;
};

int br_async_open(struct br_async *s, struct br_compare *cmp, struct br_exchange *key,
                  const struct br_identity *local, const struct br_identity *peer,
                  uint64_t now);
void br_async_tick(struct br_async *s, uint64_t now);
void br_async_cancel(struct br_async *s);
int br_async_display(struct br_async *s, uint32_t epoch, uint64_t now, char digits[7]);
int br_async_decide(struct br_async *s, uint32_t epoch, unsigned agree,
                    const uint8_t scalar[32], uint64_t now);
int br_async_receive(struct br_async *s, uint32_t epoch, unsigned kind,
                     const uint8_t *value, size_t len, uint64_t now);

#endif
