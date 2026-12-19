#include "obc_platform.h"
#include "obc_rx.h"
#define RX_STATUS 0x43c20080u
#define RX_GENERATION 0x43c20084u
#define RX_FINISHED 0x43c20088u
#define RX_WORD 0x43c20090u

void obc_rx_reset(struct obc_rx_reader *reader)
{
    volatile unsigned char *p=(volatile unsigned char *)reader;
    for (unsigned i=0;i<sizeof *reader;i++) p[i]=0;
}

static uint8_t payload_byte(const uint32_t *w, unsigned i)
{
    return (uint8_t)(w[5+(i+1)/4]>>(8*(3-(i+1)%4)));
}

static enum obc_rx_result decode(const uint32_t *w, uint32_t epoch, unsigned lt,
                                 struct obc_rx_packet *packet)
{
    unsigned fields=((w[4]&63u)<<8)|(w[5]>>24);
    unsigned type=(fields>>7)&15u, llid=(fields>>5)&3u, length=fields&31u;
    if (w[0]!=epoch || (fields>>11)!=lt) return OBC_RX_STALE;
    unsigned start=w[4]&0x80u;
    if (!w[1] || (w[2]>>28) || (w[4]&0x0fffff00u)) return OBC_RX_INVALID;
    if (start ? (type || llid || length) : (!llid ||
        !((type==3 && length<=17) || (type==4 && llid!=3 && length<=27))))
        return OBC_RX_INVALID;
    for (unsigned i=length;i<27;i++)
        if (payload_byte(w,i)) return OBC_RX_INVALID;
    packet->count=((uint64_t)(w[4]>>28)<<32)|w[3];
    packet->epoch=w[0];packet->ticket=w[1];packet->slot=w[2];
    packet->lt=lt;packet->seqn=(w[4]>>6)&1u;
    packet->type=type;packet->llid=llid;packet->length=length;
    for (unsigned i=0;i<27;i++) packet->data[i]=payload_byte(w,i);
    return start ? OBC_RX_START : OBC_RX_PACKET;
}

enum obc_rx_result obc_rx_poll(struct obc_rx_reader *reader, uint32_t epoch, unsigned lt,
                               struct obc_rx_packet *packet)
{
    if (!reader || !packet || !epoch || !lt || lt>7) return OBC_RX_INVALID;
    enum obc_rx_result result=OBC_RX_INTERRUPTED;
    uint32_t generation=obc_read32(RX_GENERATION);
    if ((generation>>31) || reader->next>=12) goto done;
    if (!reader->next) {
        reader->generation=generation;
        reader->finished=obc_read32(RX_FINISHED);
    } else if (generation!=reader->generation) goto done;
    while (reader->next<12) {
        unsigned i=reader->next;
        uint32_t status=obc_read32(RX_STATUS);
        if (status==2*i) return OBC_RX_WAIT;
        if (status!=2*i+1) goto done;
        reader->words[i]=obc_read32(RX_WORD+4*i);
        reader->next=i+1;
    }
    if (obc_read32(RX_FINISHED)!=reader->finished+1u || obc_read32(RX_GENERATION)!=generation)
        goto done;
    result=decode(reader->words,epoch,lt,packet);
done:
    obc_rx_reset(reader);
    return result;
}
