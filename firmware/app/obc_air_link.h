#ifndef OBC_AIR_LINK_H
#define OBC_AIR_LINK_H
#include <stdint.h>
extern const uint8_t *obc_air_peer;
struct obc_air_link {
    uint64_t stamp;
    uint32_t task,epoch,flags,clock,tag,cod;
    uint32_t id1_diag;
    uint8_t lt,channel,reply,id1_valid,tx_sense;
};
int obc_air_snapshot(uint32_t task,int (*cancel)(void),struct obc_air_link *out);
int obc_air_page_snapshot(uint32_t task,int (*cancel)(void),struct obc_air_link *last);
static inline void obc_page_diag(uint8_t out[5],uint32_t task,const struct obc_air_link *last)
{
    int sampled=task && last->task==task;
    int valid=sampled && last->id1_valid;
    out[0]=0xa0u | (sampled<<2) | (valid<<1) | (sampled && last->tx_sense);
    uint32_t diag=valid ? last->id1_diag : 0;
    for (unsigned i=0;i<4;i++) out[i+1]=(uint8_t)(diag>>(8*i));
}
#endif
