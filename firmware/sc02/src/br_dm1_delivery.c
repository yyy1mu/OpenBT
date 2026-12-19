#include "br_dm1_delivery.h"
#include "mbedtls/platform_util.h"
#include <errno.h>
#include <string.h>

static int matches(const struct br_delivery *d, struct br_route r)
{
    return d && r.task && r.task==d->route.task && r.link==d->route.link && r.attempt==d->route.attempt;
}

int br_delivery_cancel(struct br_delivery *d, struct br_route r)
{
    if (!matches(d,r)) return BR_ERROR;
    int rc=d->tx.ticket ? BR_DRAIN : BR_IDLE;
    br_drbg_close(&d->generator);
    mbedtls_platform_zeroize(d,sizeof *d);
    return rc;
}

static int check(struct br_delivery *d, struct br_route r, uint64_t now)
{
    if (!matches(d,r)) return BR_ERROR;
    if (now<d->deadline) return 0;
    return br_delivery_cancel(d,r)==BR_DRAIN ? BR_DRAIN : BR_ERROR;
}

int br_delivery_open(struct br_delivery *d, struct br_route r, unsigned role,
                     const uint8_t local[6], const uint8_t peer[6], uint64_t now, uint64_t deadline)
{
    if (!d || d->route.task || !r.task || !r.link || now>=deadline ||
        br_pages_open(&d->pages,r.attempt,role,local,peer)) return BR_ERROR;
    d->route=r;
    d->deadline=deadline;
    d->phase=BR_PAGES;
    return 0;
}

int br_delivery_page(struct br_delivery *d, struct br_route r, const uint8_t *p, size_t n, uint64_t now)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (d->phase!=BR_PAGES) return BR_ERROR;
    if (d->tx.len) return BR_WAIT;
    struct br_pages preview=d->pages;
    if (br_pages_record(&preview,r.attempt,BR_PAGE_TX,p,n)) return BR_ERROR;
    memcpy(d->tx.data,p,n);
    d->tx.len=n;
    return 0;
}

int br_delivery_io(struct br_delivery *d, struct br_route r, const struct br_identity *local,
                   unsigned first, uint64_t now)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (d->phase!=BR_PAGES || d->tx.len ||
        br_pages_io(&d->pages,&d->io,local,first,r.attempt,now,d->deadline)) return BR_ERROR;
    br_pages_clear(&d->pages);
    d->phase=BR_IO;
    return 0;
}

int br_delivery_start(struct br_delivery *d, struct br_route r, uint64_t now,
                      br_random_read draw, void *source, br_link_consumer consume, void *ctx)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (d->phase!=BR_IO || d->tx.len ||
        br_io_handoff(&d->io,&d->ssp,r.attempt,now,draw,source,consume,ctx)) return BR_ERROR;
    d->phase=BR_SSP;
    return 0;
}

int br_delivery_start_seeded(struct br_delivery *d, struct br_route r, uint64_t now,
                             br_random_read seed, void *source, br_link_consumer consume, void *ctx)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (d->phase!=BR_IO || d->io.phase!=IO_READY || d->tx.len || !consume) return BR_ERROR;
    if (br_drbg_open(&d->generator,r.task,r.link,r.attempt,seed,source) ||
        br_delivery_start(d,r,now,br_drbg_read,&d->generator,consume,ctx)) {
        br_delivery_cancel(d,r);
        return BR_ERROR;
    }
    return 0;
}

static void release_unused(struct br_delivery *d)
{
    if (d->generator.next && !d->ssp.attempt.source) br_drbg_close(&d->generator);
}

int br_delivery_auth(struct br_delivery *d, struct br_route r, uint64_t now,
                     br_random_read draw, void *source)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (d->phase!=BR_SSP || d->tx.len || !draw ||
        br_post_start(&d->post,r,&d->ssp,now,draw,source)) return BR_ERROR;
    d->auth_draw=draw;
    d->auth_source=source;
    d->phase=BR_AUTH;
    return 0;
}

static int stage(struct br_delivery *d, uint64_t now)
{
    if (d->tx.len || d->phase==BR_PAGES) return 0;
    struct br_offer p={0};
    if (d->phase==BR_IO) p=d->io.tx;
    else if (d->phase==BR_AUTH) {
        if (br_post_peek(&d->post,d->route,&p,now)<0) return BR_ERROR;
    } else if (br_ssp_lmp_peek(&d->ssp,&p,now)<0) return BR_ERROR;
    if (!p.len) return 0;
    int rc=BR_ERROR;
    if (p.len<=17 && (p.token>>32)==d->route.attempt) {
        d->tx.token=p.token;
        d->tx.len=p.len+1;
        d->tx.data[0]=(p.len<<3)|7;
        memcpy(d->tx.data+1,p.data,p.len);
        rc=0;
    }
    mbedtls_platform_zeroize(&p,sizeof p);
    return rc;
}

int br_delivery_service(struct br_delivery *d, struct br_route r, uint64_t now,
                        br_submit_dm1 submit, br_query_ack ack)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (!submit || !ack || stage(d,now)) return BR_ERROR;
    struct br_pending_dm1 *tx=&d->tx;
    if (!tx->len) return BR_IDLE;
    if (!tx->ticket) {
        uint32_t ticket=0;
        rc=submit(r.task,r.link,0,tx->data,tx->len,&ticket);
        if (rc==-EAGAIN && !ticket) return BR_WAIT;
        if (rc || !ticket) {
            br_delivery_cancel(d,r);
            return BR_DRAIN;
        }
        tx->ticket=ticket;
        return BR_WAIT;
    }
    rc=ack(r.task,r.link,tx->ticket);
    if (!rc) return BR_WAIT;
    if (rc!=1) return br_delivery_cancel(d,r);
    if (d->phase==BR_PAGES) rc=br_pages_record(&d->pages,r.attempt,BR_PAGE_TX,tx->data,tx->len);
    else if (d->phase==BR_IO) rc=br_io_delivered(&d->io,tx->token,now);
    else if (d->phase==BR_AUTH) rc=br_post_delivered(&d->post,r,tx->token,now);
    else {
        rc=br_ssp_lmp_delivered(&d->ssp,tx->token,now);
        release_unused(d);
    }
    mbedtls_platform_zeroize(tx,sizeof *tx);
    return rc ? BR_ERROR : BR_DELIVERED;
}

int br_delivery_receive(struct br_delivery *d, struct br_route r, uint32_t ticket, unsigned dh1,
                        const uint8_t *p, size_t n, uint64_t now)
{
    int rc=check(d,r,now);
    if (rc) return rc;
    if (!ticket || dh1 || !p || n<2 || n>18 || (p[0]&3)!=3 || (p[0]>>3)!=n-1) return BR_ERROR;
    if (d->last_rx && (ticket==d->last_rx || ticket-d->last_rx>UINT32_MAX/2)) return BR_DUPLICATE;
    if (d->tx.len) return BR_WAIT;
    d->last_rx=ticket;
    if (d->phase==BR_PAGES) return br_pages_record(&d->pages,r.attempt,BR_PAGE_RX,p,n);
    if (d->phase==BR_IO) return br_io_receive(&d->io,r.attempt,p+1,n-1,now);
    if (d->phase==BR_AUTH)
        return br_post_receive(&d->post,r,p+1,n-1,now,d->auth_draw,d->auth_source);
    rc=br_ssp_lmp_receive(&d->ssp,r.attempt,p+1,n-1,now);
    release_unused(d);
    return rc;
}
