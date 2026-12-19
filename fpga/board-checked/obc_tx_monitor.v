`timescale 1ns/1ps
`default_nettype none
module obc_tx_monitor(input wire radio_clk,radio_rstn,axi_clk,axi_rstn,strobe,mute,output wire active);
 reg prior,sending;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] sync_tx;
 always @(posedge radio_clk or negedge radio_rstn) begin
    if(!radio_rstn) begin prior<=0;sending<=0;end
    else begin
        prior<=strobe && !mute;
        sending<=prior || (strobe && !mute);
    end
 end
 always @(posedge axi_clk or negedge axi_rstn) begin
    if(!axi_rstn) sync_tx<=0;
    else sync_tx<={sync_tx[0],sending};
 end
 assign active=sync_tx[1];
endmodule
`default_nettype wire
