#include "br_numeric.h"
#include <string.h>
#include "br_hash.h"

static void wipe(uint8_t *p, unsigned size)
{
    volatile uint8_t *out=p;
    while(size--) *out++=0;
}

int br_numeric_confirm(const uint8_t u[32], const uint8_t v[32],
                       const uint8_t x[16], uint8_t confirm[16])
{
    uint8_t message[65], hash[32];
    memcpy(message,u,32);
    memcpy(message+32,v,32);
    message[64]=0;
    int status=br_hash_hmac(x,16,message,sizeof(message),hash);
    if(status==0) memcpy(confirm,hash,16);
    else wipe(confirm,16);
    wipe(message,sizeof(message));
    wipe(hash,sizeof(hash));
    return status;
}

int br_numeric_g(const uint8_t u[32], const uint8_t v[32],
                      const uint8_t x[16], const uint8_t y[16], uint32_t *out)
{
    if (!out) return -1;
    uint8_t message[96], hash[32];
    memcpy(message,u,32);
    memcpy(message+32,v,32);
    memcpy(message+64,x,16);
    memcpy(message+80,y,16);
    int status=br_hash_sha256(message,sizeof(message),hash);
    *out=((uint32_t)hash[28]<<24)|((uint32_t)hash[29]<<16)|
                   ((uint32_t)hash[30]<<8)|hash[31];
    wipe(message,sizeof(message));
    wipe(hash,sizeof(hash));
    return status;
}

uint32_t br_numeric_digits(uint32_t value)
{
    return value%1000000u;
}
