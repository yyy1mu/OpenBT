#include "obc_poll.h"
#include "obc_platform.h"
#include "obc_uart.h"
#include <errno.h>

void obc_poll_start(struct obc_poll *p, uint32_t session)
{
    obc_query_start(&p->query,session);
    p->started=0;
    p->offset=p->pending=0;
}

int obc_poll_step(struct obc_poll *p)
{
    struct obc_query *q=&p->query;
    int busy=p->pending!=0;
    if (busy && obc_timer_ticks()-p->started>=OBC_TICKS_PER_SECOND/10u) {
        obc_poll_start(p,0);
        return -ETIMEDOUT;
    }
    uint8_t byte;
    size_t sent;
    int got=obc_uart_step(&byte,q->reply+p->offset,p->pending,&sent);
    if (got<0) {
        obc_reset(&q->rx,q->rx.session,q->rx.expected);
        return got;
    }
    p->offset+=sent;
    p->pending-=sent;
    if (!got || busy) return 0;
    int n=obc_query_step(q,byte);
    if (n>0) {
        p->offset=0;
        p->pending=(size_t)n;
        p->started=obc_timer_ticks();
    }
    return 0;
}
