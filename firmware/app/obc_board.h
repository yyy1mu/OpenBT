#ifndef OBC_BOARD_H
#define OBC_BOARD_H
#include "ad9361.h"
#include "ad9361_api.h"
AD9361_InitParam obc_board_config(void);
int obc_peripherals_init(void);
#endif
