#ifndef BR_SSP_LMP_H
#define BR_SSP_LMP_H
#include "br_attempt.h"

/* Zero initialize. One owner serializes events after IO negotiation and routes
 * only deduplicated SSP LMP bodies here. Report delivery after link ACK.
 * A negative receive/decide result may still leave a failure reply to deliver.
 * Use br_attempt_display for the prompt. Cancel before role change. */
struct br_ssp_lmp {
    struct br_attempt attempt;
    uint64_t deadline;
    uint32_t epoch;
    uint8_t tid, first, failure;
};
int br_ssp_lmp_start(struct br_ssp_lmp *s, const struct br_identity *local,
                     const struct br_identity *peer, unsigned first, unsigned role,
                     uint32_t epoch, uint64_t now, uint64_t deadline,
                     br_random_read draw, void *source, br_link_consumer consume, void *ctx);
void br_ssp_lmp_tick(struct br_ssp_lmp *s, uint64_t now);
int br_ssp_lmp_cancel(struct br_ssp_lmp *s, uint32_t epoch);
int br_ssp_lmp_peek(struct br_ssp_lmp *s, struct br_offer *out, uint64_t now);
int br_ssp_lmp_delivered(struct br_ssp_lmp *s, uint64_t token, uint64_t now);
int br_ssp_lmp_receive(struct br_ssp_lmp *s, uint32_t epoch, const uint8_t *pdu,
                       size_t len, uint64_t now);
int br_ssp_lmp_decide(struct br_ssp_lmp *s, uint32_t epoch, unsigned agree, uint64_t now);
#endif
