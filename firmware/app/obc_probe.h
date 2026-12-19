#ifndef OBC_PROBE_H
#define OBC_PROBE_H
#include <stdint.h>
int obc_probe_air_ready(void);
void obc_probe_start(void);
void obc_probe_start_cancel(int (*cancel)(void));
uint8_t obc_probe_report(unsigned page,uint8_t out[8]);
#endif
