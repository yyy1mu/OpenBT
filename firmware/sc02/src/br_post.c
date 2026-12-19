#include "br_post.h"
#include "mbedtls/platform_util.h"
#include <string.h>

enum { PAIRING=1, KEY_READY, AUTHENTICATING };

static int matches(const struct br_post *s,struct br_route r)
{
    return s && r.task && r.task==s->route.task && r.link==s->route.link && r.attempt==s->route.attempt;
}

static int clear(struct br_post *s)
{
    mbedtls_platform_zeroize(s,sizeof *s);
    return -1;
}

int br_post_cancel(struct br_post *s,struct br_route r)
{
    if (!matches(s,r)) return -1;
    clear(s);
    return 0;
}

void br_post_tick(struct br_post *s,uint64_t now)
{
    if (s && s->phase && now>=s->deadline) clear(s);
}

int br_post_open(struct br_post *s,struct br_route r,unsigned role,const uint8_t local[6],
                 const uint8_t peer[6],uint64_t now,uint64_t deadline)
{
    if (!s || s->phase || !r.task || !r.link || !r.attempt || now>=deadline ||
        (role!=BR_LINK_CENTRAL && role!=BR_LINK_PERIPHERAL) || !local || !peer ||
        !memcmp(local,peer,6)) return -1;
    s->route=r;
    s->role=role;
    s->deadline=deadline;
    memcpy(s->local,local,6);
    memcpy(s->peer,peer,6);
    s->phase=PAIRING;
    return 0;
}

void br_post_collect(void *ctx,uint32_t epoch,const uint8_t link[16])
{
    struct br_post *s=ctx;
    if (!s || !epoch || epoch!=s->route.attempt) return;
    if (!link || s->phase!=PAIRING) {
        clear(s);
        return;
    }
    memcpy(s->link,link,16);
    s->phase=KEY_READY;
}

int br_post_reconnect(struct br_post *s,struct br_route r,const uint8_t key[16],
                      uint64_t now,br_random_read draw,void *ctx)
{
    br_post_tick(s,now);
    if(!matches(s,r) || s->phase!=PAIRING)return -1;
    if(s->role!=BR_LINK_PERIPHERAL || !key || !memcmp(key,(uint8_t[16]){0},16) ||
       br_sc_begin(&s->auth,r.attempt,s->role,0,key,s->local,s->peer,now,s->deadline,draw,ctx))
        return clear(s);
    memcpy(s->link,key,16);
    s->phase=AUTHENTICATING;
    return 0;
}

int br_post_start(struct br_post *s,struct br_route r,const struct br_ssp_lmp *pair,
                  uint64_t now,br_random_read draw,void *ctx)
{
    br_post_tick(s,now);
    if (!matches(s,r) || s->phase!=KEY_READY) return -1;
    if (!pair || pair->epoch!=r.attempt || pair->failure || pair->attempt.state!=BA_DERIVED ||
        pair->deadline!=s->deadline || pair->tid!=(pair->first^(s->role==BR_LINK_CENTRAL)) ||
        br_sc_begin(&s->auth,r.attempt,s->role,pair->first,s->link,s->local,s->peer,
                    now,s->deadline,draw,ctx)) return clear(s);
    s->phase=AUTHENTICATING;
    return 0;
}

static int active(struct br_post *s,struct br_route r,uint64_t now)
{
    br_post_tick(s,now);
    return matches(s,r) && s->phase==AUTHENTICATING;
}

int br_post_peek(struct br_post *s,struct br_route r,struct br_offer *out,uint64_t now)
{
    if (!active(s,r,now)) {
        if (out) memset(out,0,sizeof *out);
        return -1;
    }
    return br_sc_peek(&s->auth,out,now);
}

int br_post_delivered(struct br_post *s,struct br_route r,uint64_t token,uint64_t now)
{
    if (!active(s,r,now)) return -1;
    return br_sc_delivered(&s->auth,token,now);
}

int br_post_receive(struct br_post *s,struct br_route r,const uint8_t *p,size_t n,
                   uint64_t now,br_random_read draw,void *ctx)
{
    if (!active(s,r,now)) return -1;
    int rc=br_sc_receive(&s->auth,r.attempt,p,n,now);
    if (rc==BR_SC_REDRAW) rc=br_sc_retry(&s->auth,r.attempt,now,draw,ctx);
    return rc ? clear(s) : 0;
}

int br_post_finish(struct br_post *s,struct br_route r,uint64_t now,br_authenticated consume,void *ctx)
{
    uint8_t aco[8],aes[16];
    if (!active(s,r,now) || !consume || br_sc_take(&s->auth,r.attempt,aco,now)) return -1;
    int rc=br_sc_h3(s->link,s->role,s->local,s->peer,aco,aes);
    if (!rc) consume(ctx,r.attempt,s->link,aes,aco);
    mbedtls_platform_zeroize(aco,sizeof aco);
    mbedtls_platform_zeroize(aes,sizeof aes);
    clear(s);
    return rc;
}
