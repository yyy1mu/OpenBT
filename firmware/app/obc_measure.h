#ifndef OBC_MEASURE_H
#define OBC_MEASURE_H
#include "obc_lock.h"
#include "obc_walk.h"
#include "obc_window_diag.h"
struct obc_trial {
    uint32_t origin,target,before,after;
    enum obc_lock_result status;
    struct obc_lock_record raw;
};
#define OBC_WINDOWS 4u
struct obc_series {
    int (*cancel)(void);
    unsigned count;
    int park_error;
    struct obc_trial trials[OBC_WALK_COUNT];
    struct obc_window_diag window, records[OBC_WINDOWS];
    unsigned attempted, mask;
};
int obc_measure(void *context);
#endif
