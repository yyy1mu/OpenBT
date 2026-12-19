#ifndef AD9361_LVDS_SCAN_H
#define AD9361_LVDS_SCAN_H

#include <stdint.h>

struct ad9361_lvds_scan {
    uint16_t pass[2];
    uint8_t valid, clock_path, tap, lo, hi;
};

static inline void ad9361_lvds_scan_capture(struct ad9361_lvds_scan *scan,
        const uint8_t failed[2][16], unsigned clock_path, unsigned tap)
{
    uint16_t mask;

    *scan = (struct ad9361_lvds_scan){0};
    for (unsigned path = 0; path < 2; ++path)
        for (unsigned i = 0; i < 16; ++i)
            if (!failed[path][i])
                scan->pass[path] |= 1U << i;

    if (clock_path > 1 || tap > 15)
        return;
    mask = scan->pass[clock_path];
    if (!(mask & (1U << tap)))
        return;

    scan->valid = 1;
    scan->clock_path = clock_path;
    scan->tap = scan->lo = scan->hi = tap;
    while (scan->lo && (mask & (1U << (scan->lo - 1))))
        --scan->lo;
    while (scan->hi < 15 && (mask & (1U << (scan->hi + 1))))
        ++scan->hi;
}

extern struct ad9361_lvds_scan ad9361_boot_lvds_scan[2];

#endif
