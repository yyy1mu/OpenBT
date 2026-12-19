`timescale 1ns/1ps
`default_nettype none
module obc_slot_join(input wire radio_enable,input wire [3:0] diag_ctrl,window_ctrl,output wire [3:0] pad);
    assign pad = {radio_enable ? window_ctrl[3:1] : diag_ctrl[3:1], 1'b0};
endmodule
`default_nettype wire
