`timescale 1ns/1ps
`default_nettype none
module obc_mode_cdc(
 input wire axi_clk,axi_rstn,radio_clk,radio_rstn,write,
 input wire [2:0] value,
 output wire writable,
 output reg rejected,completed,failed,
 output wire mode_rstn,request,
 output wire [2:0] target,
 input wire ready,done,error,cancel
);
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] axi_from_axi_release;
 always @(posedge axi_clk or negedge axi_rstn)
     if (!axi_rstn) axi_from_axi_release<=0;
     else axi_from_axi_release<={axi_from_axi_release[0],1'b1};
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] axi_from_radio_release;
 always @(posedge axi_clk or negedge radio_rstn)
     if (!radio_rstn) axi_from_radio_release<=0;
     else axi_from_radio_release<={axi_from_radio_release[0],1'b1};
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_from_axi_release;
 always @(posedge radio_clk or negedge axi_rstn)
     if (!axi_rstn) radio_from_axi_release<=0;
     else radio_from_axi_release<={radio_from_axi_release[0],1'b1};
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_from_radio_release;
 always @(posedge radio_clk or negedge radio_rstn)
     if (!radio_rstn) radio_from_radio_release<=0;
     else radio_from_radio_release<={radio_from_radio_release[0],1'b1};
 wire axi_up=axi_from_axi_release[1] && axi_from_radio_release[1];
 assign mode_rstn=radio_from_axi_release[1] && radio_from_radio_release[1];
 reg pending,issued;
 reg [2:0] held;
 reg [1:0] reply;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] reply_meta,reply_sync;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [2:0] pending_sync;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [2:0] value_meta,value_sync;
 assign writable=axi_up && !pending && reply_sync==0;
 always @(posedge axi_clk or negedge axi_up) begin
     if (!axi_up) begin
         reply_meta<=0;
         reply_sync<=0;
         held<=0;
         pending<=0;
         rejected<=0;
         completed<=0;
         failed<=0;
     end else begin
         reply_meta<=reply;
         reply_sync<=reply_meta;
         rejected<=write && !writable;
         completed<=pending && reply_sync==1;
         failed<=pending && reply_sync[1];
         if (reply_sync!=0) pending<=0;
         else if (write && writable) begin
             pending<=1;
             held<=value;
         end
     end
 end
 assign target=value_sync;
 assign request=pending_sync[2] && !issued && !cancel && ready && reply==0;
 always @(posedge radio_clk or negedge mode_rstn) begin
     if (!mode_rstn) begin
         value_meta<=0;
         value_sync<=0;
         pending_sync<=0;
         issued<=0;
         reply<=0;
     end else begin
         value_meta<=held;
         value_sync<=value_meta;
         pending_sync<={pending_sync[1:0],pending};
         if (!pending_sync[2]) begin
             issued<=0;
             reply<=0;
         end else if (reply==0) begin
             if (cancel || (issued && error)) reply<=2;
             else if (issued && done) reply<=1;
             else if (request) issued<=1;
         end
     end
 end
endmodule
`default_nettype wire
