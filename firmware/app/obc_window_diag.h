#ifndef OBC_WINDOW_DIAG_H
#define OBC_WINDOW_DIAG_H
#include <stdint.h>
#include "obc_load.h"
struct obc_window_diag {
    uint64_t air_deadline;
    uint32_t task, observation, samples;
    uint8_t status, slot, locks, stopped;
    struct obc_tx_readback start_tx,stop_tx;
};
int obc_window_idle(void);
int obc_window_check(int reset, uint32_t snapshot[2]);
int obc_window_diag(struct obc_window_diag *d, int (*cancel)(void));
int obc_air_scan(struct ad9361_rf_phy *phy,struct obc_window_diag *d,int secure,int (*cancel)(void),int (*step)(uint32_t));
#endif
