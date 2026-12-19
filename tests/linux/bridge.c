#define main acl_suite
#include "../lmp/mock.c"
#undef main
#define q query
#include "obc_query.h"
#include "obc_air_cmd.h"
#include "obc_start.h"
#include "obc_window_diag.h"
#include "obc_air_link.h"
#include <errno.h>
#define SESSION USB28_SESSION
#define STREAM 0x04030201u
static unsigned scenario,starts,pos,len,phase,events,seq;
static uint8_t uart[OBC_WIRE_MAX];
static struct obc_decoder host;
int obc_uart_step(uint8_t *v,const uint8_t *data,size_t n,size_t *sent){
 *sent=n;
 if(n){
  for(size_t i=0;i<n;i++)printf("%02x",data[i]);
  puts("");fflush(stdout);events++;
  if(events!=1 && events!=3){
   char buf[2*OBC_WIRE_MAX+2];assert(pos==len && fgets(buf,sizeof buf,stdin));pos=len=0;
   for(char *b=buf;*b!='\n';b+=2){unsigned x;assert(len<OBC_WIRE_MAX && sscanf(b,"%2x",&x)==1);uart[len++]=x;}
  }
 }
 if(pos==len)return 0;
 *v=uart[pos++];return 1;
}
uint64_t obc_timer_ticks(void){static uint64_t t;return ++t;}
static int scan(struct obc_window_diag *d,int secure,int (*cancel)(void),int (*step)(uint32_t)){
 assert(!secure);reset(15,0);m[0x1c]=4;m[0x9c]=9;m[0x80]=0;phase=seq=events=0;obc_reset(&host,STREAM,1);
 d->task=4;d->stopped=scenario!=5;
 for(int i=0;i<500;i++){
  if(cancel())return -ECANCELED;
  if(take>phase){phase=take;m[0xa0]=phase;}
  if(m[0xa8]==2){if(commit==3){assert(tx[0xcc]==0x01000446 && tx[0xd0]==0x00070900);if(scenario==15)continue;}m[0xb0]=m[0xac];m[0xa8]=1;}
  if(!i){m[0x80]=1;m[0xcc]=0x660f;}
  if(phase==1 && commit==1){m[0x80]=2;m[0xcc]=0x620f;}
  if(phase==2 && events==3 && !m[0x80]){m[0x80]=3;m[0xcc]=0x01000446;m[0xd0]=0x00070800;m[0xd4]=0;}
  int rc=step(4);if(rc){if(rc==1)assert(events==5 && commit==3);return rc==1?0:rc;}
 }
 return -ETIMEDOUT;
}
int obc_safe_check(void){return scenario==8;}
int obc_temp_check(void){return 0;}
uint8_t obc_probe_report(unsigned page,uint8_t out[8]){memset(out,0,8);return page>209?18:0;}
int obc_run_air(struct obc_start *r,const struct obc_air_task *a){
    starts++;int rc=scan(a->window,a->secure,a->cancel,a->step);
    r->stage=rc?MEASURE:SHUTDOWN;
    a->window->start_tx=(struct obc_tx_readback){{40,359},3};
    a->window->stop_tx=(struct obc_tx_readback){{359,359},3};
    return rc;
}
int obc_air_page_snapshot(uint32_t task,int (*cancel)(void),struct obc_air_link *out){
 if(cancel())return -ECANCELED;
 *out=(struct obc_air_link){.task=task,.epoch=9,.lt=1,.cod=0x561234,.flags=scenario==4?1:0x7c7,.reply=scenario==12?255:127};return 0;
}
int obc_air_snapshot(uint32_t task,int (*cancel)(void),struct obc_air_link *out){return obc_air_page_snapshot(task,cancel,out);}
static struct obc_query q;
static int send(uint32_t session,unsigned seq,uint8_t *cmd){
 uint8_t frame[OBC_WIRE_MAX];int n=obc_encode(frame,sizeof frame,session,seq,cmd,4+cmd[3],1);assert(n>0);int rc=0;
 for(int i=0;i<n;i++)rc=obc_query_step(&q,frame[i]);
 if(rc<=0)return -1;
 struct obc_decoder d;obc_reset(&d,session,seq);int got=0;
 for(int i=0;i<rc;i++)got=obc_feed(&d,q.reply[i],0);
 assert(got>=7);const uint8_t *h=obc_payload(&d);assert(h[4]==cmd[1]);
 if(cmd[1]==0x16 && got==61){assert(!memcmp(h+7,cmd+4,7));if(!h[6])assert(h[14]==1 && h[15]==4 && h[28]==0x28 && h[46]==8 && (h[48]&31)==15);}
 return h[6];
}
int main(void){
 uint8_t start[]={1,0x16,0xfc,8,1,2,3,4,5,6,7,3},page[]={1,0x14,0xfc,8,1,2,3,4,5,6,7,0};
 uint8_t id[]={1,9,16,0};
 obc_air_peer=(uint8_t[]){17,0,0,0,0,2};
 obc_query_start(&q,SESSION);q.air=obc_air_command;
 assert(!send(SESSION,1,id));
 for(unsigned i=0;i<210;i++){page[11]=i;assert(!send(SESSION,i+2,page));}
 assert(send(SESSION-1,212,start)==-1 && !starts);
 assert(!send(SESSION,212,start) && starts==1 && !q.air);
 assert(!send(SESSION,212,start) && starts==1);
 assert(send(SESSION,213,start)>0 && starts==1);
 return 0;
}
