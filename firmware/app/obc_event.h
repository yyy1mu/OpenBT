#ifndef OBC_EVENT_H
#define OBC_EVENT_H
#include <stdint.h>
struct obc_event_reader { uint32_t words[4], finished; unsigned next; };
struct obc_event { uint64_t count; uint32_t epoch,ticket,attempts; };
enum obc_event_result { OBC_EVENT_ACK, OBC_EVENT_WAIT, OBC_EVENT_INTERRUPTED, OBC_EVENT_STALE, OBC_EVENT_INVALID };
void obc_event_reset(struct obc_event_reader *reader);
enum obc_event_result obc_event_poll(struct obc_event_reader *reader,uint32_t epoch,struct obc_event *event);
#endif
