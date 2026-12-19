#ifndef OBC_SESSION_TEST_H
#define OBC_SESSION_TEST_H
#include <stdint.h>
extern uint32_t obc_bist_diag[4];
extern uint32_t obc_bist_before_shutdown;
int obc_bist_start(void);
void obc_session_test(uint8_t report[8]);
#endif
