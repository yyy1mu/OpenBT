`timescale 1ns/1ps
`default_nettype none
module obc_air_rx(
 input wire clk,reset,live,room,offer,seqn,take,done,ok,accepted,commit,
 input wire [2:0] lt,
 input wire [31:0] epoch,ticket,rid,rep,
 input wire [35:0] count,
 input wire [27:0] slot,
 input wire [256:0] candidate,
 input wire [215:0] result,
 output wire request,verdict,pass,fault,saved_seq,
 output wire [13:0] fields,saved_fields,
 output wire [215:0] cipher,
 output wire [31:0] mic,
 output reg [35:0] saved_count,
 output reg [31:0] saved_epoch,
 output wire [383:0] record
);
 wire [4:0] len=candidate[7:3];
 wire [31:0] trailer=candidate[8+len*8+:32];
 assign mic={trailer[7:0],trailer[15:8],trailer[23:16],trailer[31:24]};
 assign fields={lt,candidate[256]?4'd4:4'd3,candidate[1:0],len};
 genvar k;
 generate for(k=0;k<27;k=k+1)begin: lane
   assign cipher[215-8*k-:8]=k<len ? candidate[8+8*k+:8] : 8'd0;
 end endgenerate
 reg pending;
 reg [31:0] saved_ticket;
 reg [27:0] saved_slot;
 reg [14:0] header;
 assign saved_seq=header[14];
 assign saved_fields=header[13:0];
 wire enabled=live && !reset && lt!=0 && epoch!=0;
 assign request=enabled && offer && !pending && room;
 always @(posedge clk)begin
   if(!enabled || done)begin
     pending<=0;saved_epoch<=0;saved_count<=0;saved_slot<=0;saved_ticket<=0;header<=0;
   end else if(take)begin
     pending<=1;saved_epoch<=epoch;saved_count<=count;saved_slot<=slot;saved_ticket<=ticket;header<={seqn,fields};
   end
 end
 assign verdict=enabled && pending && done && rep==saved_epoch && epoch==saved_epoch && saved_count==count &&
                rid==saved_ticket && ticket==saved_ticket && slot==saved_slot && lt==header[13:11];
 assign pass=verdict && ok && room;
 assign fault=live && ((accepted!=commit) || (accepted && !pass) || (take && !request));
 assign record=(commit && accepted && pass) ? {saved_epoch,saved_ticket,4'd0,saved_slot,saved_count[31:0],saved_count[35:32],21'd0,header,result} : 384'd0;
endmodule
`default_nettype wire
