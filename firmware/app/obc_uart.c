#include "obc_uart.h"
#include "obc_platform.h"
#include <errno.h>

#define UART_REG 0x43c01000u
#define BAUD 3125000u
#define DIVISOR (100000000u/(16u*BAUD))
_Static_assert(DIVISOR*16u*BAUD==100000000u, "inexact UART rate");
enum { DATA=0, IER=4, FCR=8, LCR=12, MCR=16, LSR=20 };
enum { RX_VALID=1, RX_ERRORS=0x9e, TX_FIFO_EMPTY=0x20, FIFO_BYTES=16 };

static uint8_t read_reg(unsigned offset)
{
    return (uint8_t)obc_read32(UART_REG+offset);
}

static void write_reg(unsigned offset, uint8_t value)
{
    obc_write32(UART_REG+offset,value);
}

int obc_uart_init(void)
{
    write_reg(LCR,3);
    write_reg(IER,0);
    write_reg(MCR,0);
    write_reg(LCR,0x83);
    write_reg(DATA,DIVISOR & 255u);
    write_reg(IER,DIVISOR >> 8);
    unsigned divisor=read_reg(DATA);
    divisor|=(unsigned)read_reg(IER)<<8;
    write_reg(LCR,3);
    if (divisor!=DIVISOR || read_reg(LCR)!=3 || read_reg(IER)!=0) return -EIO;
    write_reg(FCR,1);
    write_reg(FCR,7);
    return 0;
}

int obc_uart_step(uint8_t *rx, const uint8_t *tx, size_t len, size_t *sent)
{
    if (!sent) return -EINVAL;
    *sent=0;
    if (len && !tx) return -EINVAL;
    uint8_t status=read_reg(LSR);
    if (status & RX_ERRORS) {
        write_reg(FCR,3);
        return -EIO;
    }
    int received=rx && (status & RX_VALID);
    if (received) *rx=read_reg(DATA);
    if (status & TX_FIFO_EMPTY) {
        size_t count=len<FIFO_BYTES ? len : FIFO_BYTES;
        for (size_t i=0;i<count;++i) write_reg(DATA,tx[i]);
        *sent=count;
    }
    return received;
}
