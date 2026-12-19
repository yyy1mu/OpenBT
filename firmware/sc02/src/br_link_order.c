#include "br_link_order.h"
#include "mbedtls/platform_util.h"

int br_f2_local(const uint8_t w[32], unsigned role, const struct br_f23_party *local,
                const struct br_f23_party *peer, uint8_t out[16])
{
    if (role == BR_LINK_CENTRAL) return br_f2_btlk(w, local, peer, out);
    if (role == BR_LINK_PERIPHERAL) return br_f2_btlk(w, peer, local, out);
    if (out) mbedtls_platform_zeroize(out, 16);
    return -1;
}
