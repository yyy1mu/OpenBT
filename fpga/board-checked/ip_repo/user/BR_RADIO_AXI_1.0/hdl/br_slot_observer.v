`timescale 1ns/1ps
`default_nettype none
module br_slot_observer(
    input wire clk,rst_n,enable,sample_valid,
    input wire [3:0] ctrl_in,
    input wire [6:0] channel,
    input wire rx_locked,tx_locked,rf_ready,
    output wire [31:0] diag
);
    reg was_enabled,valid;
    reg [6:0] changes,observed_channel;
    reg [3:0] pins;
    reg [2:0] flags;
    reg [9:0] dwell;
    wire changed=ctrl_in!=pins;
    always @(posedge clk) begin
        was_enabled<=rst_n && enable;
        if(!rst_n) begin
            valid<=0;changes<=0;pins<=0;observed_channel<=0;flags<=0;dwell<=0;
        end else if(enable) begin
            valid<=1;
            pins<=ctrl_in;
            observed_channel<=channel;
            flags<={tx_locked,rx_locked,rf_ready};
            if(!was_enabled) changes<=0;
            else if(changed && !(&changes)) changes<=changes+1'b1;
            if(!was_enabled || changed) dwell<=0;
            else if(sample_valid && !(&dwell)) dwell<=dwell+1'b1;
        end
    end
    assign diag={valid,changes,pins,observed_channel,flags,dwell};
endmodule
`default_nettype wire
