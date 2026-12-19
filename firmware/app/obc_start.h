#ifndef OBC_START_H
#define OBC_START_H
#include "obc_load.h"
#include "ad9361_lvds_scan.h"
enum obc_stage { RESET_CHECK, IO_SETUP, PHY_SETUP, RX_SCAN, ADC_CLOCK, WINDOWS, PIN_CHECK, MEASURE, SHUTDOWN, THERMAL };
struct obc_start {
    enum obc_stage stage;
    int error,leave_error,reset_error,park_error;
    struct obc_load load;
    struct ad9361_lvds_scan rx;
    int32_t rx_delay,tx_delay;
    uint32_t live, checks[3][2];
};
struct obc_window_diag;
struct obc_air_task {
    struct obc_window_diag *window;
    int secure;
    int (*cancel)(void);
    int (*step)(uint32_t);
};
int obc_run_air(struct obc_start *,const struct obc_air_task *);
int obc_run_diag(struct obc_start *,int (*measure)(void *),void *);
#endif
