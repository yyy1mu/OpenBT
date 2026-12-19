#include "obc_temp.h"
#include "obc_probe.h"
#include "service.h"
#include "obc_safe.h"
#include "obc_poll.h"
#include "obc_uart.h"
#include <errno.h>

#include "obc_air_cmd.h"
#include "obc_platform.h"
static struct obc_poll link;

static struct obc_decoder startup;
static int stopped;

static int startup_cancel(void)
{
    if (stopped) return 1;
    for (unsigned i=0;i<16;i++) {
        uint8_t byte;
        size_t sent;
        int got=obc_uart_step(&byte,NULL,0,&sent);
        if (got<0) return stopped=1;
        if (!got) break;
        int n=obc_feed(&startup,byte,1);
        if (n<=0) continue;
        const uint8_t *h=obc_payload(&startup);
        if (n==4 && h[0]==1 && h[1]==0x15 && h[2]==0xfc && !h[3]) return stopped=1;
        startup.expected=1;
    }
    return 0;
}

int obc_sc_procedures_ready(void)
{
    return obc_probe_air_ready() && obc_read32(0x43c501a8u)==0x53432401u &&
           obc_read32(0x43c20010u)==0xc6e2016cu && obc_read32(0x43c2002cu)==32u;
}

int obc_boot(void)
{
    obc_poll_start(&link,0);
    if (obc_safe_init() || obc_uart_init() || obc_safe_check()) return -EIO;
    stopped=0;
    obc_reset(&startup,USB28_SESSION,1);
    obc_probe_start_cancel(startup_cancel);
    obc_reset(&startup,0,0);
    if (obc_safe_check()) return -EIO;
    obc_poll_start(&link,USB28_SESSION);
    if (obc_probe_air_ready()) {
        link.query.bond=obc_air_bond;
        link.query.watch=obc_air_watch_report;
        link.query.start_report=obc_air_start_report;
    }
    return 0;
}

int obc_service(void)
{
    (void)obc_temp_check();
    if (!link.query.rx.session) return -EACCES;
    if (obc_safe_check()) {
        obc_poll_start(&link,0);
        obc_safe_init();
        return -EIO;
    }
    int rc=obc_poll_step(&link);
    if (rc==-EIO) return 0;
    if (rc<0) obc_poll_start(&link,0);
    return rc;
}
