`timescale 1ns/1ps
`default_nettype none
module obc_event(input wire clk,cpu,wrst,rrst,cancel,taken,attempt,commit,
 input wire [31:0] epoch,id,input wire [35:0] count,
 output wire admit,output reg fault,output wire valid,output wire [1:0] index,output wire [31:0] word,input wire pop);
 wire ready;
 reg reserved;
 reg [99:0] identity;
 reg [27:0] attempts;
 assign admit=ready && !cancel && !reserved && !fault;
 wire invalid=(taken && (!admit || epoch==0)) || (attempt && (!reserved || commit)) ||
              (commit && (!reserved || !ready || attempts==0));
 wire publish=commit && !cancel && !invalid && !fault;
 obc_event_fifo fifo(clk,cpu,wrst,rrst,publish,{identity,attempts},ready,valid,index,word,pop);
 always @(posedge clk or posedge wrst)begin
   if(wrst)begin reserved<=0;identity<=0;attempts<=0;fault<=0;end
   else if(cancel)begin reserved<=0;identity<=0;attempts<=0;end
   else if(fault || invalid || publish)begin
     reserved<=0;identity<=0;attempts<=0;fault<=fault || invalid;
   end else if(taken)begin
     reserved<=1;identity<={epoch,id,count};attempts<=0;
   end else if(attempt && !(&attempts))attempts<=attempts+1'b1;
 end
endmodule
`default_nettype wire
