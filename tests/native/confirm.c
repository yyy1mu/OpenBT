#include "obc_air_cmd.c"
#include <stdio.h>
#include "obc_platform.h"
#include <stdlib.h>
#include <assert.h>
static unsigned f,t,index_word,halt,available,reads,probe_reads,mode_reads,gen_reads;
uint64_t obc_timer_ticks(void){return f==16 && reads==4?100:++t;}
static int check_cancel(void){return f==7 || (f==14 && reads==4);}
uint32_t obc_read32(uintptr_t a){assert(!halt || a==0x43c2002c);switch(a){
 case 0x43c2017c:return f==30 ? 0x80830108u : 0;
 case 0x43c20080:case 0x43c20088:return 0;
 case 0x43c20084:return 11;
 case 0x43c20110:
  gen_reads++;
  if(f==21 && gen_reads==3)return 12;
  if(f==22)return 0x8000000bu;
  if(f==30)return 0x8000000cu;
  return f==9 || (f==15 && reads==4) || (f==17 && reads==2)?12:11;
 case 0x43c20104:return f==23?9:8;
 case 0x43c20108:return f==24?7:8;
 case 0x43c20100:return f==25?32:f==26?9:1;
 case 0x43c20178:
  mode_reads++;
  return (f==10 && mode_reads==1) || (f==19 && reads==4)?0x33:0x43;
 case 0x43c2002c:
  if(halt)return 32;
  probe_reads++;
  if(f==29)return 0x104;
  if(f==30)return 0x30;
  if(f==31 && reads==1)return 0x10;
  return (f==11 && probe_reads==1) || (f==18 && reads==4)?16:f==27 && reads==3?36:4;
 case 0x43c200c0:return (index_word%4)*2+(index_word<available);
 case 0x43c200c4:return f==6?0:index_word/4;
 case 0x43c200d0:case 0x43c200d4:case 0x43c200d8:case 0x43c200dc:{
 uint32_t w[]={f==2?9:8,f==3?2:1,0,f==4?0x10000001:f==5?0:f==1?3:1};
 assert(a==0x43c200d0+4*index_word && index_word<available);reads++;return w[index_word++];}
 default:abort();}}
void obc_write32(uintptr_t a,uint32_t v){assert(a==0x43c2002c && v==1);halt++;}
int main(int argc,char **argv){
 int receipt=argc==3 && !strcmp(argv[2],"--mock-receipt");
 assert(argc==2 || receipt);f=atoi(argv[1]);
 struct obc_air_lmp s={.cancel=check_cancel,.trace={.host_accept=1,.packets=27},.accepted=1,.local=1,.peer=1,.queue={.task=3,.epoch=8},.sc={.task=3,.epoch=8,.attempt=2,.phase=6,.lt=1,.deadline=100,.ticket={8,11}}};
 if(f==8)t=100;
 if(f==12)s.queue.task=5;
 if(f==13)s.queue.epoch=9;
 if(f==20)s.sc.ticket.epoch=7;
 if(f==28){s.events.next=4;s.queue.epoch=9;}
 int rc=0;
 for(available=0;available<=4 && !rc;available++){
   rc=obc_lmp_step(&s);
   if(available<4)assert(!s.encrypted);
 }
 if(f<2){assert(!rc && s.encrypted && s.lmp_acked==1 && reads==4 && !halt && s.first_attempts==(f?3:1));
 assert(s.tx_count==1 && gen_reads==18 && mode_reads==6 && probe_reads==6);
 assert(!obc_lmp_step(&s) && s.lmp_acked==1 && reads==4 && s.tx_count==1);}
 else {if((f>=14 && f<=16) || f==18 || f==19)assert(reads==4);assert(rc<0 && !s.encrypted && s.failed && halt==1 && !s.lmp_acked);assert(obc_lmp_step(&s)<0 && halt==1);}
 if(rc<0){
   assert(!s.tx_count && !s.first_attempts && !s.events.next && !s.sc.ticket.epoch);
   assert(s.trace.error==rc && s.trace.phase==6 && s.trace.detail==6 && s.trace.progress==15);
   uint8_t result[49]={0};obc_air_trace_pack(result+1,&s);
   const uint8_t *b=result+24;
   assert(!result[0] && !result[48]);
   if(f==30)assert(b[12]==0x85 && b[20]==8 && b[21]==1 && b[22]==0x83 && b[23]==0x80);
   else assert(b[20]==27 && !b[21] && !b[22] && !b[23]);
   if(rc!=-ESTALE){assert(b[8]==17 && (rc==(f==8 || f==16?-ETIMEDOUT:f==7 || f==14?-ECANCELED:-EPROTO)));return 0;}
   const unsigned cause[]={ [9]=5,[10]=7,[11]=6,[12]=1,[13]=2,[15]=5,[17]=5,[18]=6,[19]=7,[20]=3,[21]=8,[22]=5,[23]=5,[24]=5,[25]=5,[26]=5,[27]=6,[28]=2,[29]=6,[30]=5,[31]=6 };
   const unsigned words=(f==15 || f==18 || f==19)?4:f==17?2:f==27?3:f==31?1:0;
   if(!receipt)printf("case=%u reads=%u site=%u phase=%u detail=%u cause=%u words=%u cfg=%u probe=%u mode=%u gen=%u status=%u event=%u\n",
          f,reads,b[8],b[9],b[10],b[12],b[13],b[14],b[15],b[16],b[17],b[18],b[19]);
   fflush(stdout);
   assert(f<sizeof cause/sizeof *cause && cause[f] && reads==words && b[8]==(words==4?26:25));
   assert(b[12]==(cause[f]|(f==30?128:0)) && b[13]==(f==28?255:words));
   if(cause[f]<=3){assert(!gen_reads && !probe_reads && !mode_reads);for(int j=14;j<=19;j++)assert(b[j]==255);}
   else {
     assert(b[14]==(cause[f]!=5?CFG_HANDED:f==23?CFG_STALE:f==24?CFG_SUBMITTED:f==26?CFG_ERROR:CFG_INTERRUPTED));
     assert(b[15]==(f==29?255:f==30?48:f==27?36:cause[f]==6?16:4) && b[16]==(cause[f]==7?0x33:0x43));
     assert(b[17]==(f==30?3:f==22?2:f==9 || f==15 || f==17 || f==21?1:0));
     assert(b[18]==(f==25?32:f==26?9:1) && b[19]==((words%4)*2+(words>0 && words<4)));
   }
   if(receipt){
     const struct obc_window_diag window={.task=5,.stopped=1,.status=5,.start_tx={{40,359},3},.stop_tx={{359,359},3}};
     const struct obc_air_link page={.task=5,.flags=0xffc7,.reply=127,.tx_sense=1,.id1_valid=1,.id1_diag=0x013f80ac};
     enum { SDK_ESTALE=133 };
     assert(s.trace.error==-ESTALE && halt==1);
     s.trace.error=-SDK_ESTALE;
     s.trace.ended=OBC_TICKS_PER_SECOND;
     obc_air_trace_pack(result+1,&s);
     obc_air_result(result+1,&window,&page);
     assert(!result[0] && !result[48]);
     assert(fwrite(result+1,1,OBC_AIR_RESULT_SIZE,stdout)==OBC_AIR_RESULT_SIZE);
   }
 }
}
