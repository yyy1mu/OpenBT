#ifndef OBC_WALK_H
#define OBC_WALK_H
#define OBC_WALK_COUNT 36u
static inline unsigned obc_walk_to(unsigned i)
{
    static const unsigned char step[6]={0,1,5,2,4,3};
    if (i>=OBC_WALK_COUNT) return 255;
    return (i/6+step[i%6])%6;
}
static inline unsigned obc_walk_from(unsigned i)
{
    if (i>=OBC_WALK_COUNT) return 255;
    return i%6 ? obc_walk_to(i-1) : 7;
}
#endif
