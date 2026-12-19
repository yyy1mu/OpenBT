#include "obc_event.h"
#include "obc_platform.h"
#define EVENT_STATUS 0x43c200c0u
#define EVENT_FINISHED 0x43c200c4u
#define EVENT_WORD 0x43c200d0u

void obc_event_reset(struct obc_event_reader *reader)
{
    volatile unsigned char *p=(volatile unsigned char *)reader;
    for(unsigned i=0;i<sizeof *reader;i++) p[i]=0;
}

enum obc_event_result obc_event_poll(struct obc_event_reader *reader,uint32_t epoch,
                                     struct obc_event *event)
{
    if(!reader || !event || !epoch) return OBC_EVENT_INVALID;
    uint32_t finished=obc_read32(EVENT_FINISHED);
    if(reader->next>=4 || (reader->next && reader->finished!=finished)) goto interrupted;
    reader->finished=finished;
    while(reader->next<4){
        unsigned i=reader->next;
        uint32_t status=obc_read32(EVENT_STATUS);
        if((status>>1)!=i) goto interrupted;
        if(!(status&1u)) return OBC_EVENT_WAIT;
        reader->words[i]=obc_read32(EVENT_WORD+4*i);
        reader->next=i+1;
    }
    if(obc_read32(EVENT_FINISHED)!=finished+1u) goto interrupted;
    const uint32_t *w=reader->words;
    uint32_t attempts=w[3]&0x0fffffffu;
    enum obc_event_result result=OBC_EVENT_INVALID;
    if(w[0] && attempts){
        result=OBC_EVENT_STALE;
        if(w[0]==epoch){
            event->epoch=w[0];
            event->ticket=w[1];
            event->count=((uint64_t)w[2]<<4)|(w[3]>>28);
            event->attempts=attempts;
            result=OBC_EVENT_ACK;
        }
    }
    obc_event_reset(reader);
    return result;
interrupted:
    obc_event_reset(reader);
    return OBC_EVENT_INTERRUPTED;
}
