#ifndef OBC_LOAD_H
#define OBC_LOAD_H
#include "obc_profiles.h"
enum load_phase { PRECHECK, ATTEN, TUNE, CAPTURE, STORE, PARK, LOCK_OUTPUT, RECALL, CHECK, READY };
struct obc_load { enum load_phase phase; unsigned dir,slot; int cleanup; struct obc_matches matches; };
struct obc_tx_readback { uint16_t code[2]; uint8_t valid; };
int obc_air_tx_begin(struct ad9361_rf_phy *,struct obc_tx_readback *);
int obc_air_tx_end(struct ad9361_rf_phy *,struct obc_tx_readback *);
int obc_diag_attenuate(struct ad9361_rf_phy *);
int obc_load_windows(struct ad9361_rf_phy *,struct obc_load *);
int obc_leave_windows(struct ad9361_rf_phy *);
#endif
