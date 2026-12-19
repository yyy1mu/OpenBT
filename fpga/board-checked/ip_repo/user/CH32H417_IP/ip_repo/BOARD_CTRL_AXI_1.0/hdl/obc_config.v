`timescale 1ns/1ps
module obc_config(input wire cpu,radio,reset,cpu_clear,radio_clear,abort_partial,put,input wire [2:0] addr,input wire [31:0] data,
 output wire ready,reject,input wire accept,output wire load,output wire [31:0] epoch,output wire role,output wire [1:0] seqn,output wire [127:0] key,output wire [63:0] iv,
 output wire [2:0] next_word,output wire [31:0] submitted,output wire handed);
 (* ram_style="block" *) reg [31:0] mem[0:7];
 reg [31:0] q;reg [255:0] stage;
 reg request,ack,scrub,waiting;
 (* ASYNC_REG="TRUE" *) reg [1:0] req_sync,ack_sync;
 reg [2:0] wi;
 reg [31:0] last_epoch,candidate;
 reg [2:0] wa,ra;
 reg [31:0] wd;
 reg we=0,re=0,drain=0;
 assign next_word=scrub ? 0 : wi;
 assign submitted=last_epoch;
 assign handed=waiting && ack_sync[1]==request && !cpu_clear;
 assign ready=!cpu_clear && !scrub && !waiting && !drain;
 assign reject=put && (!ready || addr!=wi || (wi==0 && data<=last_epoch) || (wi==1 && (|data[31:4] || (!data[3] && |data[2:1]))));
 wire write_word=put && !reject;
 always @(posedge cpu)begin
   if(reset)last_epoch<=0;
   else if(write_word && wi==7)last_epoch<=candidate;
   we<=!cpu_clear && (scrub || write_word);
   wa<=wi;
   wd<=write_word ? data : 32'd0;
   drain<=scrub && wi==7;
 end
 always @(posedge cpu)begin
   if(we)mem[wa]<=wd;
 end
 always @(posedge cpu or posedge cpu_clear)begin
   if(cpu_clear)begin
     wi<=0;scrub<=1;request<=0;waiting<=0;ack_sync<=0;candidate<=0;
   end else begin
     ack_sync<={ack_sync[0],ack};
     if(scrub)begin
       wi<=wi+1'b1;
       if(wi==7)scrub<=0;
     end else if(waiting)begin
       if(ack_sync[1]==request)begin waiting<=0;scrub<=1;end
     end else if(abort_partial && wi!=0)begin
       wi<=0;scrub<=1;candidate<=0;
     end else if(write_word)begin
       if(wi==0)candidate<=data;
       wi<=wi+1'b1;
       if(wi==7)begin request<=!request;waiting<=1;candidate<=0;end
     end
   end
 end
 reg [3:0] fetched;
 reg valid_q,pending,last_q;
 wire read_word=!radio_clear && req_sync[1]!=ack && !fetched[3];
 always @(posedge radio)begin
   re<=read_word;
   ra<=fetched[2:0];
 end
 always @(posedge radio)begin
   if(re)q<=mem[ra];
   else q<=0;
 end
 assign epoch=pending ? stage[255:224] : 0;
 assign role=pending && stage[192];
 assign seqn=pending ? (stage[195] ? stage[194:193] : 2'b11) : 2'b00;
 assign key=pending ? stage[191:64] : 0;
 assign iv=pending ? stage[63:0] : 0;
 assign load=pending && accept && !radio_clear;
 always @(posedge radio or posedge radio_clear)begin
   if(radio_clear)begin
     last_q<=0;req_sync<=0;ack<=0;fetched<=0;valid_q<=0;pending<=0;stage<=0;
   end else begin
     req_sync<={req_sync[0],request};
     valid_q<=re;last_q<=re && ra==7;
     if(read_word)fetched<=fetched+1'b1;
     if(valid_q)begin
       stage<={stage[223:0],q};
       if(last_q)pending<=1;
     end
     if(load)begin ack<=req_sync[1];pending<=0;stage<=0;fetched<=0;end
   end
 end
endmodule
