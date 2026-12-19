#include "obc_config.h"
#include "obc_platform.h"
#define STATUS 0x43c20100u
#define SUBMITTED 0x43c20104u
#define DELIVERED 0x43c20108u
#define GENERATION 0x43c20110u
#define WORD 0x43c20120u

static uint32_t pack(const uint8_t *p)
{
    return ((uint32_t)p[0]<<24) | ((uint32_t)p[1]<<16) | ((uint32_t)p[2]<<8) | p[3];
}

static enum obc_config_result submit_words(struct obc_config_ticket *ticket,uint32_t epoch,
                                            unsigned control,const uint8_t key[16],const uint8_t iv[8])
{
    if(!ticket || !key || !iv || !epoch) return CFG_INVALID;
    uint32_t gen=obc_read32(GENERATION);
    if(gen>>31) return CFG_INTERRUPTED;
    if(obc_read32(SUBMITTED)>=epoch) return CFG_STALE;
    for(unsigned i=0;i<8;i++){
        uint32_t status=obc_read32(STATUS);
        if(obc_read32(GENERATION)!=gen || (status&32u)) return CFG_INTERRUPTED;
        if(!i && !status) return CFG_BUSY;
        if(status!=2*i+1) return CFG_ERROR;
        uint32_t value=i==0 ? epoch : i==1 ? control :
                       i<6 ? pack(key+4*(i-2)) : pack(iv+4*(i-6));
        obc_write32(WORD+4*i,value);
    }
    uint32_t submitted=obc_read32(SUBMITTED);
    if(obc_read32(GENERATION)!=gen) return CFG_INTERRUPTED;
    if(submitted!=epoch) return CFG_ERROR;
    ticket->epoch=epoch;
    ticket->generation=gen;
    return CFG_SUBMITTED;
}

enum obc_config_result obc_config_poll(const struct obc_config_ticket *ticket)
{
    if(!ticket || !ticket->epoch || ticket->generation>>31) return CFG_INVALID;
    if(obc_read32(GENERATION)!=ticket->generation) return CFG_INTERRUPTED;
    uint32_t submitted=obc_read32(SUBMITTED);
    uint32_t handed=obc_read32(DELIVERED);
    uint32_t status=obc_read32(STATUS);
    if(obc_read32(GENERATION)!=ticket->generation || (status&32u)) return CFG_INTERRUPTED;
    if(submitted!=ticket->epoch) return CFG_STALE;
    if(status>1 || handed>submitted) return CFG_ERROR;
    return handed==submitted ? CFG_HANDED : CFG_SUBMITTED;
}

enum obc_config_result obc_config_submit(struct obc_config_ticket *ticket,uint32_t epoch,
                                        unsigned peripheral,const uint8_t key[16],const uint8_t iv[8])
{
    if(peripheral>1) return CFG_INVALID;
    return submit_words(ticket,epoch,peripheral,key,iv);
}

enum obc_config_result obc_config_seeded(struct obc_config_ticket *ticket,uint32_t epoch,
                                        unsigned peripheral,unsigned tx_seqn,unsigned rx_seqn,const uint8_t key[16],const uint8_t iv[8])
{
    if(peripheral>1 || tx_seqn>1 || rx_seqn>1) return CFG_INVALID;
    return submit_words(ticket,epoch,8u | tx_seqn<<2 | rx_seqn<<1 | peripheral,key,iv);
}
