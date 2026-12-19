#ifndef OBC_UART_H
#define OBC_UART_H
#include <stdint.h>
#include <stddef.h>
int obc_uart_init(void);
int obc_uart_step(uint8_t *rx, const uint8_t *tx, size_t len, size_t *sent);
#endif
