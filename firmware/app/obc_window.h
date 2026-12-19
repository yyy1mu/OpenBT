#ifndef OBC_WINDOW_H
#define OBC_WINDOW_H
#include <stdint.h>
enum obc_window_result { WINDOW_OK, WINDOW_CANCELLED, WINDOW_TIMEOUT, WINDOW_STALE, WINDOW_INVALID };
enum obc_window_result obc_window_sample(uint32_t task, int (*cancel)(void), uint8_t *slot, uint32_t *observation);
#endif
