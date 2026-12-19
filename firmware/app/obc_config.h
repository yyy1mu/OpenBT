#ifndef OBC_CONFIG_H
#define OBC_CONFIG_H
#include <stdint.h>
struct obc_config_ticket { uint32_t epoch,generation; };
enum obc_config_result { CFG_INVALID,CFG_STALE,CFG_BUSY,CFG_INTERRUPTED,CFG_ERROR,CFG_SUBMITTED,CFG_HANDED };
enum obc_config_result obc_config_submit(struct obc_config_ticket *ticket,uint32_t epoch,
                                        unsigned peripheral,const uint8_t key[16],const uint8_t iv[8]);
enum obc_config_result obc_config_poll(const struct obc_config_ticket *ticket);
enum obc_config_result obc_config_seeded(struct obc_config_ticket *ticket,uint32_t epoch,
                                        unsigned peripheral,unsigned tx_seqn,unsigned rx_seqn,const uint8_t key[16],const uint8_t iv[8]);
#endif
