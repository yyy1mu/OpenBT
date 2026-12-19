#include "obc_session_test.h"
#include "obc_temp.h"
#include "obc_start.h"
#include "obc_window_diag.h"
#include "obc_board.h"
#include "obc_safe.h"
#include "obc_lock.h"
#include "obc_clock.h"
#include "obc_dac.h"
#include "obc_platform.h"
#include <errno.h>

static int prepare(struct obc_start *r,struct ad9361_rf_phy **phy)
{
    int rc=obc_safe_init();
    if (rc) return rc;
    if (obc_read32(0x43c20150u)!=((62500u<<16)|2002u)) return -ENODEV;
    if (!obc_window_check(1,r->checks[0]) || !obc_lock_park()) return -EIO;
    r->stage=THERMAL;
    if ((rc=obc_temp_start())) return rc;
    r->stage=IO_SETUP;
    if ((rc=obc_peripherals_init()) || (rc=obc_safe_check())) return rc;
    if ((rc=obc_temp_check())) {r->stage=THERMAL;return rc;}
    r->stage=PHY_SETUP;
    AD9361_InitParam cfg=obc_board_config();
    rc=ad9361_init(phy,&cfg);
    int thermal=obc_temp_check();
    if (thermal) {r->stage=THERMAL;return thermal;}
    if (rc) return rc;
    r->stage=RX_SCAN;
    r->rx=ad9361_boot_lvds_scan[0];
    if (!*phy || !r->rx.valid || r->rx.clock_path>1 || r->rx.tap>15 ||
        !(r->rx.pass[r->rx.clock_path]&(1u<<r->rx.tap)) || ad9361_boot_lvds_scan[1].valid) return -EIO;
    r->rx_delay=ad9361_spi_read((*phy)->spi,REG_RX_CLOCK_DATA_DELAY);
    r->tx_delay=ad9361_spi_read((*phy)->spi,REG_TX_CLOCK_DATA_DELAY);
    int32_t expected_rx=r->rx.clock_path?DATA_CLK_DELAY(r->rx.tap):RX_DATA_DELAY(r->rx.tap);
    int32_t expected_tx=FB_CLK_DELAY(cfg.tx_fb_clock_delay)|TX_DATA_DELAY(cfg.tx_data_delay);
    if (r->rx_delay!=expected_rx || r->tx_delay!=expected_tx) return -EIO;
    r->stage=ADC_CLOCK;
    if ((rc=obc_clock_check()) || (rc=obc_dac_idle())) return rc;
    if (!obc_window_check(0,r->checks[1])) return -EIO;
    r->stage=WINDOWS;
    return obc_load_windows(*phy,&r->load);
}

static int run(struct obc_start *r,int (*measure)(void *),void *context,const struct obc_air_task *air)
{
    *r=(struct obc_start){.stage=RESET_CHECK,.rx_delay=-32768,.tx_delay=-32768};
    for (unsigned i=0;i<3;i++) r->checks[i][0]=r->checks[i][1]=UINT32_MAX;
    struct ad9361_rf_phy *phy=NULL;
    r->error=prepare(r,&phy);
    if (r->stage==WINDOWS) {
        int thermal=obc_temp_check();
        if (thermal) {r->stage=THERMAL;r->error=thermal;}
    }
    if (!r->error) {
        r->stage=PIN_CHECK;
        r->error=obc_clock_check();
        r->live=obc_read32(0x43c20154u);
        if (!r->error && (r->live!=31u || obc_dac_idle())) r->error=-EIO;
        if (!r->error) {
            r->stage=MEASURE;
            r->error=air ? obc_air_scan(phy,air->window,air->secure,air->cancel,air->step) : measure(context);
            obc_bist_before_shutdown=obc_read32(0x43c20010u);
        }
        if (!r->error) r->stage=SHUTDOWN;
        int thermal=obc_temp_check();
        if (thermal) {r->stage=THERMAL;r->error=thermal;}
        else if (!obc_window_idle()) r->leave_error=-EIO;
        else r->leave_error=obc_leave_windows(phy);
    }
    r->reset_error=obc_safe_init();
    if (r->reset_error || obc_read32(0x43c20150u)!=((62500u<<16)|2002u) || !obc_window_check(1,r->checks[2]) || !obc_lock_park()) r->park_error=-EIO;
    if (phy) ad9361_remove(phy);
    if (r->reset_error || r->park_error || r->leave_error || r->load.cleanup) return -EIO;
    return r->error;
}

int obc_run_diag(struct obc_start *r,int (*measure)(void *),void *context)
{
    if (!r || !measure) return -EINVAL;
    return run(r,measure,context,NULL);
}

int obc_run_air(struct obc_start *r,const struct obc_air_task *air)
{
    if (!r || !air || !air->window || !air->cancel || !air->step ||
        (air->secure!=0 && air->secure!=1)) return -EINVAL;
    *air->window=(struct obc_window_diag){0};
    int rc=run(r,NULL,NULL,air);
    if (r->reset_error || r->leave_error || r->park_error || r->load.cleanup || obc_safe_check()) {
        air->window->stopped=0;
        return -EIO;
    }
    return rc;
}
