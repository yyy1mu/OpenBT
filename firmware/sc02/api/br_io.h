#ifndef BR_IO_H
#define BR_IO_H
#include "br_ssp_lmp.h"

enum { IO_INVALID, IO_NUMERIC, IO_PASSKEY, IO_OOB, IO_UNAUTH };
enum { IO_IDLE, IO_SEND_REQ, IO_WAIT_REQ, IO_WAIT_RES, IO_SEND_RES,
       IO_SEND_REJECT, IO_COLLISION, IO_WAIT_COLLISION, IO_READY, IO_USED, IO_CANCELLED,
       IO_TIMEOUT, IO_DENIED };
enum { BR_SC_LOCAL_HOST=1, BR_SC_LOCAL_CONTROLLER=2, BR_SC_PEER_HOST=4,
       BR_SC_PEER_CONTROLLER=8, BR_SC_BOTH=15 };

/* Zero initialize. Supply negotiated SC support, a fresh epoch and an absolute
 * attempt deadline. Dispatch ordered, deduplicated IO PDUs. Report delivery
 * before dispatching a response. A failed receive can leave a rejection in tx. */
struct br_io {
    struct br_offer tx;
    struct br_identity local, peer;
    uint64_t deadline;
    uint32_t epoch;
    unsigned role;
    uint8_t first, phase, reason, serial, collided;
};
unsigned br_io_model(const struct br_identity *a, const struct br_identity *b);
int br_io_begin(struct br_io *s, const struct br_identity *local, const uint8_t peer[6],
                unsigned first, unsigned role, unsigned features,
                uint32_t epoch, uint64_t now, uint64_t deadline);
void br_io_tick(struct br_io *s, uint64_t now);
int br_io_cancel(struct br_io *s, uint32_t epoch);
int br_io_delivered(struct br_io *s, uint64_t token, uint64_t now);
int br_io_receive(struct br_io *s, uint32_t epoch, const uint8_t *pdu, size_t len, uint64_t now);
int br_io_handoff(struct br_io *s, struct br_ssp_lmp *lmp, uint32_t epoch, uint64_t now,
                  br_random_read draw, void *source, br_link_consumer consume, void *ctx);
#endif
