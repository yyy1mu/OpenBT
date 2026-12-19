#include "obc_dac.h"
#include "obc_clock.h"
#include "obc_platform.h"
#include "obc_map.h"
#include <errno.h>

#define VERSION (OBC_DAC_BASE + 0x00u)
#define CONFIG (OBC_DAC_BASE + 0x0cu)
#define RESETN (OBC_DAC_BASE + 0x40u)
#define SYNC (OBC_DAC_BASE + 0x44u)
#define MODE (OBC_DAC_BASE + 0x48u)
#define RATE (OBC_DAC_BASE + 0x4cu)
#define SELECT(c) (OBC_DAC_BASE + 0x418u + 64u * (c))
#define R1_MODE (1u << 5)
#define RELEASE 3u
#define BR_SAMPLES 2u
#define ZERO 3u

static int compatible(void)
{
    return obc_read32(VERSION) == 0x90062u && (obc_read32(CONFIG) & 0xffu) == 0x60u;
}

static int verify_lanes(uint32_t source)
{
    int rc = 0;
    for (unsigned c = 0; c < 4; ++c)
        if (obc_read32(SELECT(c)) != (c < 2 ? source : ZERO)) rc = -EIO;
    return rc;
}

int obc_dac_mute(void)
{
    for (unsigned c = 0; c < 4; ++c) obc_write32(SELECT(c), ZERO);
    if (!verify_lanes(ZERO)) return 0;
    obc_write32(RESETN, 0);
    return -EIO;
}

static int configured(void)
{
    return obc_read32(RESETN) == RELEASE && obc_read32(RATE) == 1 &&
           obc_read32(MODE) == R1_MODE;
}

int obc_dac_idle(void)
{
    if (!compatible()) return -ENODEV;
    if (!configured()) return -EIO;
    return verify_lanes(ZERO);
}

int obc_dac_init(void)
{
    if (!compatible()) return -ENODEV;
    obc_write32(RESETN, 0);
    int rc = obc_dac_mute();
    if (rc || obc_read32(RESETN)) return -EIO;
    obc_write32(RATE, 1);
    obc_write32(MODE, R1_MODE);
    if (obc_read32(RATE) != 1 || obc_read32(MODE) != R1_MODE) return -EIO;
    obc_write32(RESETN, RELEASE);
    rc = obc_dac_idle();
    if (rc) {
        obc_write32(RESETN, 0);
        return rc;
    }
    obc_write32(SYNC, 1);
    return 0;
}

int obc_dac_select_br(void)
{
    int rc = obc_dac_idle();
    if (rc == -ENODEV) return rc;
    if (!rc) rc = obc_clock_check();
    if (!rc) {
        obc_write32(SELECT(0), BR_SAMPLES);
        obc_write32(SELECT(1), BR_SAMPLES);
        rc = verify_lanes(BR_SAMPLES);
        if (!rc) rc = obc_clock_check();
        if (!rc && !configured()) rc = -EIO;
    }
    if (rc && obc_dac_mute()) return -EIO;
    return rc;
}

int obc_dac_pair_ready(void)
{
    if (!compatible() || !configured()) return -EIO;
    return verify_lanes(BR_SAMPLES);
}
