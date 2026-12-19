`timescale 1ns/1ps
`default_nettype none
module obc_start_gate(
 input wire clk,reset,live,held,stop_commit,stop_seq,offer,resume_offer,seqn,accepted,
 input wire [31:0] epoch,ticket,
 input wire [27:0] slot,
 input wire [2:0] lt,
 input wire [256:0] packet,
 output wire take,decision,output reg received
);
 reg [31:0] bound_epoch,last_ticket;
 reg [27:0] saved_slot;
 reg [2:0] member;
 reg pending,expected;
 wire valid=live && !reset && held && bound_epoch==epoch && member==lt && lt!=0 && epoch!=0;
 assign take=valid && !pending && !received && offer && resume_offer && ticket>last_ticket &&
             seqn==expected && !packet[256] && packet[7:3]==17 && packet[1:0]==3 && packet[15:8]==8'h22;
 assign decision=valid && pending && last_ticket==ticket && saved_slot==slot;
 always @(posedge clk)begin
   if(reset || !live || (!held && !stop_commit))begin
     bound_epoch<=0;last_ticket<=0;saved_slot<=0;member<=0;pending<=0;expected<=0;received<=0;
   end else if(stop_commit)begin
     bound_epoch<=epoch;last_ticket<=ticket;member<=lt;expected<=!stop_seq;pending<=0;received<=0;
   end else begin
     pending<=take;
     if(take)begin last_ticket<=ticket;saved_slot<=slot;end
     if(decision && accepted)received<=1;
   end
 end
endmodule
`default_nettype wire
