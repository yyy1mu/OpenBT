#ifndef OBC_TEMP_H
#define OBC_TEMP_H
#include <stdint.h>
int obc_sensor_init(void);
int obc_sensor_read(int32_t *mc);
int obc_temp_start(void);
int obc_temp_check(void);
#endif
