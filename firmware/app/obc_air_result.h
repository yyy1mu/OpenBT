#ifndef OBC_AIR_RESULT_H
#define OBC_AIR_RESULT_H
#include "obc_air_cmd.h"
#include "obc_air_link.h"
#include "obc_window_diag.h"

static inline void obc_air_result(uint8_t out[OBC_AIR_RESULT_SIZE],const struct obc_window_diag *d,const struct obc_air_link *last)
{
    out[0]=d->stopped;
    for (unsigned i=0;i<4;i++) out[i+1]=(uint8_t)(d->task>>(i*8));
    out[5]=d->status;
    out[6]=(uint8_t)last->flags;
    out[7]=(uint8_t)(last->flags>>8);
    out[8]=last->reply;
    obc_page_diag(out+9,d->task,last);
    out[14]=0x28;
    for (unsigned i=0;i<4;i++) {
        const struct obc_tx_readback *tx=i<2 ? &d->start_tx : &d->stop_tx;
        unsigned ch=i&1u;
        uint16_t code=(tx->valid&(1u<<ch)) ? tx->code[ch] : UINT16_MAX;
        out[15+2*i]=(uint8_t)code;
        out[16+2*i]=(uint8_t)(code>>8);
    }
}
#endif
