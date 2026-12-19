#ifndef BR_FIXED_CLOCK_H
#define BR_FIXED_CLOCK_H

#include <stdint.h>

static inline int br_fixed_clock_allowed(unsigned dual, unsigned lvds,
                                         const uint32_t *rx, const uint32_t *tx)
{
    static const uint32_t expected_rx[] = {983040000, 245760000, 122880000, 61440000, 30720000, 30720000};
    static const uint32_t expected_tx[] = {983040000, 122880000, 122880000, 61440000, 30720000, 30720000};
    if (dual || !lvds || !rx || !tx)
        return 0;
    for (unsigned i = 0; i < sizeof(expected_rx) / sizeof(expected_rx[0]); ++i)
        if (rx[i] != expected_rx[i] || tx[i] != expected_tx[i])
            return 0;
    return 1;
}

#endif
