#ifndef OBC_AIR_ACL_H
#define OBC_AIR_ACL_H
#include <stdint.h>
struct obc_air_packet { uint8_t data[28],size,dh1,seqn; };
struct obc_air_acl {
    uint32_t task,epoch,rx_pending,tx_pending,rx_last;
    struct obc_air_packet held;
};
int obc_air_receive(struct obc_air_acl *,struct obc_air_packet *);
int obc_air_submit(struct obc_air_acl *,const struct obc_air_packet *);
int obc_air_ack(struct obc_air_acl *);
#endif
