`timescale 1ns/1ps
`default_nettype none
module obc_lock_trace #(parameter integer LIMIT=62500, GUARD=1252)(
 input wire clk,rst_n,start,cancel,tx_active,
 input wire [2:0] target,slot,
 input wire [1:0] lock_sample,
 output reg busy,done,
 output reg [2:0] status,origin,dest,
 output reg [1:0] initial_locks,at_guard,final_locks,
 output reg [15:0] elapsed,rx_first,tx_first,rx_last,tx_last
);
 wire [15:0] stamp=elapsed+16'd1;
 wire [2:0] fault=tx_active ? 3'd3 : cancel ? 3'd1 :
     busy ? (slot!=dest ? 3'd2 : start ? 3'd5 : 3'd0) :
     target>5 ? 3'd4 : 3'd0;
 always @(posedge clk) begin
   if(!rst_n || (!busy && start)) begin
     busy<=rst_n && fault==0;
     done<=rst_n && fault!=0;
     status<=rst_n ? fault : 0;
     origin<=rst_n ? slot : 0;
     dest<=rst_n ? target : 0;
     initial_locks<=rst_n ? lock_sample : 0;
     at_guard<=0;final_locks<=0;elapsed<=0;
     rx_first<=0;tx_first<=0;rx_last<=0;tx_last<=0;
   end else if(busy) begin
     if(fault!=0) begin
       busy<=0;done<=1;status<=fault;
     end else begin
       elapsed<=stamp;
       final_locks<=lock_sample;
       if(stamp==GUARD) at_guard<=lock_sample;
       if(!lock_sample[0]) begin
         if(rx_first==0) rx_first<=stamp;
         rx_last<=stamp;
       end
       if(!lock_sample[1]) begin
         if(tx_first==0) tx_first<=stamp;
         tx_last<=stamp;
       end
       if(stamp==LIMIT) begin busy<=0;done<=1;end
     end
   end
 end
endmodule
`default_nettype wire
