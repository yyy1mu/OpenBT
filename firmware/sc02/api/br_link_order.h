#ifndef BR_LINK_ORDER_H
#define BR_LINK_ORDER_H
#include "br_f23.h"

/* Internal role identifiers. Translate the baseband role explicitly, independently
 * of the SSP initiator and the HCI role byte. Use only after both checks. */
enum { BR_LINK_CENTRAL = 0x4243, BR_LINK_PERIPHERAL = 0x4250 };
int br_f2_local(const uint8_t w[32], unsigned role, const struct br_f23_party *local,
                const struct br_f23_party *peer, uint8_t out[16]);
#endif
