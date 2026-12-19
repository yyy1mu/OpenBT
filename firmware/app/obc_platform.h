#ifndef OBC_PLATFORM_H
#define OBC_PLATFORM_H

#include <stdint.h>

#define OBC_TICKS_PER_SECOND 333333343u

uint32_t obc_read32(uintptr_t address);
void obc_write32(uintptr_t address, uint32_t value);
uint64_t obc_timer_ticks(void);

#endif
