#ifndef OBC_LOCK_H
#define OBC_LOCK_H
#include <stdint.h>
enum obc_lock_result { LOCK_PENDING, LOCK_CAPTURED, LOCK_LATE, LOCK_LOST, LOCK_INVALID,
    LOCK_STALE, LOCK_ABORTED, LOCK_TIMEOUT, LOCK_CANCELLED, LOCK_UNSAFE };
struct obc_lock_ticket { uint64_t started; uint32_t expected; unsigned polls; };
struct obc_lock_record { uint32_t header, result, rx, tx, live; };
int obc_lock_park(void);
enum obc_lock_result obc_lock_begin(struct obc_lock_ticket *t,unsigned target);
enum obc_lock_result obc_lock_poll(struct obc_lock_ticket *t,struct obc_lock_record *out,int cancel);
enum obc_lock_result obc_lock_poll_raw(struct obc_lock_ticket *,struct obc_lock_record *,int,struct obc_lock_record *);
#endif
