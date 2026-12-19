`timescale 1ns/1ps
`default_nettype none
module obc_crypto_command(
 input wire cpu,radio,cpu_clear,radio_clear,start,
 input wire [1:0] op,input wire [31:0] target,
 output wire [7:0] status,output wire ready,
 input wire live,quiet,input wire [31:0] epoch,
 output reg hold,output wire retire,output wire [31:0] retire_epoch,
 input wire retired,input wire [1:0] seqn
);
 reg request,ack,waiting,valid;
 reg [33:0] command;
 reg [5:0] response,result;
 (* ASYNC_REG="TRUE" *) reg [2:0] req_sync,ack_sync;
 (* ASYNC_REG="TRUE" *) reg [33:0] cmd_meta,cmd_data;
 (* ASYNC_REG="TRUE" *) reg [5:0] rsp_meta,rsp_data;
 assign ready=!cpu_clear && !waiting;
 assign status=cpu_clear ? 0 : {result,valid,waiting};
 always @(posedge cpu)begin
   rsp_meta<=response;rsp_data<=rsp_meta;
 end
 always @(posedge radio)begin
   cmd_meta<=command;cmd_data<=cmd_meta;
 end
 always @(posedge cpu or posedge cpu_clear)begin
   if(cpu_clear)begin
     request<=0;waiting<=0;valid<=0;result<=0;command<=0;ack_sync<=0;
   end else begin
     ack_sync<={ack_sync[1:0],ack};
     if(start && ready && target!=0)begin
       command<={op,target};request<=!request;waiting<=1;valid<=0;result<=0;
     end else if(waiting && ack_sync[2]==request)begin
       waiting<=0;valid<=1;result<=rsp_data;
     end
   end
 end
 reg confirming;
 wire incoming=req_sync[2]!=ack;
 wire matched=live && epoch!=0 && epoch==cmd_data[31:0];
 assign retire_epoch=cmd_data[31:0];
 assign retire=!radio_clear && incoming && !confirming && matched && hold && quiet && cmd_data[33:32]==2;
 always @(posedge radio or posedge radio_clear)begin
   if(radio_clear)begin
     req_sync<=0;ack<=0;response<=0;hold<=0;confirming<=0;
   end else begin
     req_sync<={req_sync[1:0],request};
     if(!live)hold<=0;
     if(confirming)begin
       confirming<=0;ack<=req_sync[2];response<=retired ? {seqn,4'b1001} : 6'd0;
       if(retired)hold<=0;
     end else if(retire)confirming<=1;
     else if(incoming)begin
       ack<=req_sync[2];response<=0;
       if(matched)case(cmd_data[33:32])
         0:begin hold<=1;response<={3'b0,hold && quiet,2'b11};end
         1:begin hold<=0;response<=1;end
         3:response<={3'b0,hold && quiet,hold,1'b1};
         default:response<=0;
       endcase
     end
   end
 end
endmodule
`default_nettype wire
