#include "obc_platform.h"
#include "obc_tx.h"
#define GENERATION 0x43c20110u
#define TX_STATUS 0x43c20020u
#define TX_ABORT 0x43c20024u
#define TX_RECEIPT 0x43c20028u
#define TX_WORD 0x43c20040u

enum obc_tx_result obc_tx_submit(uint32_t epoch, uint32_t id, unsigned lt, unsigned type,
                                unsigned llid, const uint8_t *data, unsigned length)
{
    if (!epoch || !lt || lt>7 || !llid || (length && !data) ||
        !((type==3 && llid<=3 && length<=17) || (type==4 && llid<=2 && length<=27)))
        return OBC_TX_INVALID;
    uint32_t header=(lt<<11)|(type<<7)|(llid<<5)|length;
    uint32_t words[10]={epoch,id,header>>8,header<<24};
    for (unsigned i=0;i<length;i++)
        words[3+(i+1)/4]|=(uint32_t)data[i]<<(8*(3-(i+1)%4));
    uint32_t expected=0x80000000u|((obc_read32(TX_RECEIPT)+1u)&0x7fffffffu);
    for (unsigned i=0;i<10;i++) {
        uint32_t status=obc_read32(TX_STATUS);
        if (!i && !status) return OBC_TX_BUSY;
        if (status!=2*i+1) return OBC_TX_INTERRUPTED;
        obc_write32(TX_WORD+4*i,words[i]);
    }
    return obc_read32(TX_RECEIPT)==expected ? OBC_TX_QUEUED : OBC_TX_INTERRUPTED;
}

enum obc_tx_result obc_tx_start_state(void)
{
    uint32_t status=obc_read32(TX_STATUS);
    if (status==0x20u) return OBC_TX_BLOCKED;
    if (status==1) return OBC_TX_READY;
    return status ? OBC_TX_INTERRUPTED : OBC_TX_BUSY;
}

enum obc_tx_result obc_tx_rearm(uint32_t generation)
{
    uint32_t receipt=obc_read32(TX_RECEIPT);
    if (generation>>31 || receipt>>31 || obc_tx_start_state()!=OBC_TX_BLOCKED ||
        obc_read32(GENERATION)!=generation) return OBC_TX_INTERRUPTED;
    obc_write32(TX_ABORT,1);
#if defined(__arm__)
    __asm__ volatile("dsb sy" ::: "memory");
#endif
    if (obc_tx_start_state()!=OBC_TX_READY || obc_read32(TX_RECEIPT)!=receipt ||
        obc_read32(GENERATION)!=generation) return OBC_TX_INTERRUPTED;
    return OBC_TX_READY;
}
