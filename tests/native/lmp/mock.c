#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "obc_air_acl.h"
#include "obc_platform.h"
static uint32_t m[256],tx[256],fault,commit,take;
static struct obc_air_acl q;
static struct obc_air_packet p,r;
uint32_t obc_read32(uintptr_t a){
 unsigned i=a-0x43c50000u;assert(i<256 && !(i%4));
 if(i==0xe8 && fault==1)m[0x80]++;
 if(i==0xe8 && fault==2)m[0x9c]++;
 return m[i];
}
void obc_write32(uintptr_t a,uint32_t v){
 unsigned i=a-0x43c50000u;assert(i<256 && !(i%4));
 if(i==0x80){assert(v==m[i]);take++;m[i]=0;return;}
 assert(i>=0xcc && i<=0xec);tx[i]=v;
 if(i==0xe8 && fault==3)m[0x1c]++;
 if(i==0xec){assert(v==9);commit++;if(fault!=4)m[0xac]++;m[0xa8]=fault==5?4:2;}
}
static void reset(unsigned h,unsigned d){
 q=(struct obc_air_acl){.task=7,.epoch=9};p=(struct obc_air_packet){.size=1+(h>>3),.dh1=d};
 memset(m,0,sizeof m);memset(tx,255,sizeof tx);memset(&r,0,sizeof r);fault=commit=take=0;
 m[0x18]=0xe0000006;m[0x1c]=7;m[0x9c]=9;m[0x98]=0x41520101;m[0xa4]=0x41540101;m[0xa8]=1;m[0xac]=10;m[0x80]=13;m[0xe8]=2|d;
 for(unsigned j=0;j<28;j++){p.data[j]=j?j:h;m[0xcc+4*(j/4)]|=(uint32_t)p.data[j]<<(8*(j%4));}
}
int main(void){
 for(unsigned d=0;d<2;d++)for(unsigned h=0;h<256;h++){
  reset(h,d);unsigned id=h&3,n=h>>3;
  if(!id||n>(d?27:17)||(id==3&&(d||!n))){assert(obc_air_receive(&q,&r)<0 && !take);assert(obc_air_submit(&q,&p)<0 && !commit);continue;}
  assert(!obc_air_receive(&q,&r)&&take==1&&!r.size);
  m[0xa0]=12;assert(!obc_air_receive(&q,&r)&&!r.size);
  m[0xa0]=13;assert(obc_air_receive(&q,&r)==1 && r.size==p.size && r.seqn==1 && r.dh1==d && !memcmp(r.data,p.data,p.size));
  assert(!obc_air_receive(&q,&r)&&take==1);
  assert(obc_air_submit(&q,&p)==1 && commit==1 && tx[0xe8]==d);
  for(unsigned j=0;j<28;j++)assert(((tx[0xcc+4*(j/4)]>>(8*(j%4)))&255)==(j<p.size?p.data[j]:0));
  assert(!obc_air_submit(&q,&p)&&commit==1);m[0xb0]=11;assert(!obc_air_ack(&q));m[0xa8]=1;assert(obc_air_ack(&q)==1&&!obc_air_ack(&q));
 }
 for(int i=1;i<=2;i++){reset(15,0);fault=i;assert(obc_air_receive(&q,&r)<0&&!take);}
 for(int i=3;i<=5;i++){reset(15,0);fault=i;assert(obc_air_submit(&q,&p)<0&&commit==(i!=3));}
 reset(15,0);m[0xe8]=4;assert(obc_air_receive(&q,&r)<0&&!take);
 reset(15,0);p.size++;assert(obc_air_submit(&q,&p)<0&&!commit);
 reset(15,0);assert(!obc_air_receive(&q,&r));m[0xa0]=13;m[0x9c]++;assert(obc_air_receive(&q,&r)<0&&!r.size);
 reset(15,0);m[0xa8]=2;assert(!obc_air_submit(&q,&p)&&!commit);m[0xa8]=5;assert(obc_air_submit(&q,&p)<0&&!commit);
 for(int i=0;i<4;i++){reset(15,0);assert(obc_air_submit(&q,&p)==1);m[0xa8]=1;m[0xb0]=11;int reg[]={0x18,0xac,0xb0,0xa4};m[reg[i]]++;assert(obc_air_ack(&q)<0);}
 puts("PASS 512 header/type combinations RX+TX, pending, stale, invalid, padding, ACK"); return 0;
}
