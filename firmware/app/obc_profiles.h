#ifndef OBC_PROFILES_H
#define OBC_PROFILES_H
#include <stdint.h>
struct ad9361_rf_phy;
struct obc_profiles { uint8_t data[2][6][16]; };
struct obc_matches { uint8_t mask[2][8]; };
int obc_profiles_check(struct ad9361_rf_phy *,const struct obc_profiles *,struct obc_matches *);
#endif
