#ifndef OBC_OBSERVATION_H
#define OBC_OBSERVATION_H
#include <stdint.h>
static inline int obc_window_confirmed(uint32_t word)
{
    unsigned slot=(word>>21)&7u, channel=(word>>13)&127u;
    unsigned center=6u+13u*slot;
    return (word&0x80101c00u)==0x80001c00u && (word&1023u)>=615u &&
           slot<6 && channel<=78 && channel+7u>=center && channel<=center+7u;
}
#endif
