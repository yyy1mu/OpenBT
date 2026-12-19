#include "obc_frame.h"
#include <errno.h>

enum { WAIT, BODY, ESCAPED, FLAG=0x7e, ESC=0x7d, HEADER=11 };

static uint32_t get32(const uint8_t *p)
{
    return p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

static void put32(uint8_t *p, uint32_t x)
{
    for (unsigned i=0; i<4; ++i) p[i]=(uint8_t)(x>>(8*i));
}

static uint32_t checksum(const uint8_t *p, size_t n)
{
    uint32_t crc=UINT32_MAX;
    while (n--) {
        crc ^= *p++;
        for (unsigned i=0; i<8; ++i) crc=(crc>>1)^(0xedb88320u & (0u-(crc&1u)));
    }
    return ~crc;
}

static int valid(const uint8_t *p, size_t n, int host)
{
    if (!p || !n || n>OBC_H4_MAX) return 0;
    switch (*p) {
    case 1: return host && n>=4 && n==4u+p[3];
    case 2: return n>=5 && n==5u+p[3]+256u*p[4];
    case 4: return !host && n>=3 && n==3u+p[2];
    default: return 0;
    }
}

int obc_encode(uint8_t *out, size_t capacity, uint32_t session, uint32_t seq,
               const uint8_t *h4, size_t len, int from_host)
{
    if (!out || !session || !seq || !valid(h4,len,from_host)) return -EINVAL;
    uint8_t raw[OBC_RAW_MAX];
    raw[0]=1;
    put32(raw+1,session);
    put32(raw+5,seq);
    raw[9]=(uint8_t)len;
    raw[10]=(uint8_t)(len>>8);
    for (size_t i=0; i<len; ++i) raw[HEADER+i]=h4[i];
    put32(raw+HEADER+len,checksum(raw,HEADER+len));
    size_t size=2+HEADER+len+4;
    for (size_t i=0; i<HEADER+len+4; ++i) size+=raw[i]==FLAG || raw[i]==ESC;
    volatile uint8_t *wipe=raw;
    if (size>capacity) {
        for(size_t i=0;i<HEADER+len+4;i++)wipe[i]=0;
        return -ENOSPC;
    }
    *out++=FLAG;
    for (size_t i=0; i<HEADER+len+4; ++i) {
        uint8_t v=raw[i];
        wipe[i]=0;
        if (v==FLAG || v==ESC) { *out++=ESC; v^=32; }
        *out++=v;
    }
    *out=FLAG;
    return (int)size;
}

void obc_reset(struct obc_decoder *d, uint32_t session, uint32_t expected)
{
    d->session=session;
    d->expected=expected;
    d->state=WAIT;
    d->used=0;
    volatile uint8_t *p=d->raw;
    for (size_t i=0; i<sizeof d->raw; ++i) p[i]=0;
}

const uint8_t *obc_payload(const struct obc_decoder *d)
{
    return d->raw+HEADER;
}

int obc_feed(struct obc_decoder *d, uint8_t byte, int from_host)
{
    if (byte==FLAG) {
        unsigned state=d->state, n=d->used;
        d->state=BODY;
        d->used=0;
        if (state==ESCAPED) return -EINVAL;
        if (!n) return 0;
        const uint8_t *p=d->raw;
        if (n<HEADER+4 || p[0]!=1 || n!=HEADER+4u+p[9]+256u*p[10] ||
            get32(p+n-4)!=checksum(p,n-4)) return -EINVAL;
        if (!d->session || !d->expected || get32(p+1)!=d->session ||
            get32(p+5)!=d->expected) return -EACCES;
        if (!valid(p+HEADER,n-HEADER-4,from_host)) return -EINVAL;
        ++d->expected;
        return (int)(n-HEADER-4);
    }
    if (d->state==WAIT) return 0;
    if (d->state==ESCAPED) {
        byte^=32;
        if (byte!=FLAG && byte!=ESC) goto discard;
        d->state=BODY;
    } else if (byte==ESC) {
        d->state=ESCAPED;
        return 0;
    }
    if (d->used==sizeof d->raw) goto discard;
    d->raw[d->used++]=byte;
    return 0;
discard:
    d->state=WAIT;
    d->used=0;
    return -EINVAL;
}
