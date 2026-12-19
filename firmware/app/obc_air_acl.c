#include "obc_air_acl.h"
#include "obc_platform.h"
#include <errno.h>
#define BASE 0x43c50000u
#define READ(i) obc_read32(BASE+(i))
#define WRITE(i,v) obc_write32(BASE+(i),(v))

static int active(const struct obc_air_acl *q)
{
    return q && q->task && q->epoch && READ(0x98)==0x41520101u &&
        READ(0xa4)==0x41540101u && READ(0x18)==0xe0000006u &&
        READ(0x1c)==q->task && READ(0x9c)==q->epoch;
}

static int valid(const struct obc_air_packet *p)
{
    unsigned id=p->data[0]&3u,n=p->data[0]>>3;
    return id && p->dh1<=1 && n<=(p->dh1?27u:17u) && p->size==n+1 &&
        (id!=3 || (!p->dh1 && n));
}

int obc_air_receive(struct obc_air_acl *q,struct obc_air_packet *out)
{
    if (!out) return -EINVAL;
    *out=(struct obc_air_packet){0};
    if (!active(q)) return -ESTALE;
    if (!q->rx_pending) {
        uint32_t t=READ(0x80);
        if (!t) return 0;
        if (t==q->rx_last || t==READ(0xa0)) return -ESTALE;
        struct obc_air_packet p={0};
        for (unsigned i=0;i<28;i+=4) {
            uint32_t w=READ(0xcc+i);
            for (unsigned j=0;j<4;j++) p.data[i+j]=(uint8_t)(w>>(8*j));
        }
        uint32_t meta=READ(0xe8);
        p.dh1=meta&1u;
        p.seqn=meta>>1;
        p.size=1+(p.data[0]>>3);
        if (meta>3 || !valid(&p)) return -EPROTO;
        for (unsigned i=p.size;i<28;i++) p.data[i]=0;
        if (READ(0x80)!=t || !active(q)) return -ESTALE;
        WRITE(0x80,t);
        if (READ(0x80)==t || !active(q)) return -ESTALE;
        q->held=p;
        q->rx_pending=t;
    }
    if (READ(0xa0)!=q->rx_pending) return 0;
    if (!active(q)) return -ESTALE;
    *out=q->held;
    q->rx_last=q->rx_pending;
    q->rx_pending=0;
    return 1;
}

int obc_air_submit(struct obc_air_acl *q,const struct obc_air_packet *p)
{
    if (!p || !valid(p)) return -EINVAL;
    if (!active(q)) return -ESTALE;
    uint32_t status=READ(0xa8);
    if (status&4u) return -EIO;
    if (q->tx_pending || (status&3u)!=1) return 0;
    uint32_t before=READ(0xac);
    for (unsigned i=0;i<28;i+=4) {
        uint32_t w=0;
        for (unsigned j=0;j<4 && i+j<p->size;j++) w|=(uint32_t)p->data[i+j]<<(8*j);
        WRITE(0xcc+i,w);
    }
    WRITE(0xe8,p->dh1);
    if ((READ(0xa8)&7u)!=1 || READ(0xac)!=before || !active(q)) return -ESTALE;
    WRITE(0xec,q->epoch);
    uint32_t t=READ(0xac);
    if (!t || t==before || (READ(0xa8)&4u) || !active(q)) return -ESTALE;
    q->tx_pending=t;
    return 1;
}

int obc_air_ack(struct obc_air_acl *q)
{
    if (!active(q)) return -ESTALE;
    if (!q->tx_pending) return 0;
    uint32_t s=READ(0xa8);
    if (s&4u) return -EIO;
    if ((s&3u)!=1) return 0;
    if (READ(0xac)!=q->tx_pending || READ(0xb0)!=q->tx_pending ||
        (READ(0xa8)&7u)!=1 || !active(q)) return -ESTALE;
    q->tx_pending=0;
    return 1;
}
