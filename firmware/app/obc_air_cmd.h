#ifndef OBC_AIR_CMD_H
#define OBC_AIR_CMD_H
#include <stdint.h>
#define OBC_AIR_RESULT_SIZE 47u
#define USB28_SESSION 0x4f424328u
#define OBC_ACK_REPORT_SIZE 44u
#define OBC_START_REPORT_SIZE 46u
uint8_t obc_air_start_report(uint32_t stream,uint32_t task,uint8_t out[OBC_START_REPORT_SIZE]);
struct br_ram_seed;
uint8_t obc_air_watch_report(uint32_t stream,uint32_t task,uint8_t out[OBC_ACK_REPORT_SIZE]);
int obc_sc_procedures_ready(void);
enum { OBC_BIND=4, OBC_RECONNECT=5 };
uint8_t obc_air_bond(uint8_t *,uint32_t,struct br_ram_seed *,unsigned,uint32_t,const uint8_t *);
uint8_t obc_air_secure(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream,struct br_ram_seed *seed);
uint8_t obc_air_command(uint8_t result[OBC_AIR_RESULT_SIZE],uint32_t stream);
#endif
