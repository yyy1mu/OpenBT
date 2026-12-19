#ifndef OBC_MODE_REQUEST_H
#define OBC_MODE_REQUEST_H
#include "obc_platform.h"
#include "obc_start_diag.h"
#include <errno.h>

enum obc_mode_id { OBC_IDLE, OBC_RF_DIAG, OBC_RX_ONLY, OBC_BR_PLAIN, OBC_BR_ENCRYPTED };

static inline int obc_mode_request(unsigned target, uint32_t timeout, int (*cancel)(void))
{
    if (target>OBC_BR_ENCRYPTED || !timeout) return -EINVAL;
    uint64_t start=obc_timer_ticks();
    int issued=0;
    for (unsigned tries=0;tries<65536;++tries) {
        if (cancel && cancel()) return -ECANCELED;
        if (obc_timer_ticks()-start>=timeout) return -ETIMEDOUT;
        uint32_t status=obc_read32(0x43c20178u);
        if(target==OBC_BR_ENCRYPTED && obc_start_diag.stage==SC_MODE && !obc_start_diag.closed){
            obc_start_diag.polls[WAIT_MODE]=tries+1;
            obc_start_diag.mode=(uint8_t)status;
        }
        if ((status & ~0x77u) || (status>>4)>OBC_BR_ENCRYPTED || (status&6u)==6u) return -EPROTO;
        if (!(status&1u)) continue;
        if (!issued) {
            obc_write32(0x43c20174u,target);
            issued=1;
            continue;
        }
        if ((status>>4)!=target || !(status&6u)) return -EPROTO;
        return status&4u ? -EIO : 0;
    }
    return -ETIMEDOUT;
}
#endif
