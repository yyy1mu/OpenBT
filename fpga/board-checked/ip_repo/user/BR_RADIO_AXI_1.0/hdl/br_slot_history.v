`timescale 1ns/1ps
`default_nettype none
module br_slot_history(
    input wire clk,rst_n,enable,sample_valid,
    input wire [3:0] ctrl_in,
    input wire [6:0] channel,
    input wire rx_locked,tx_locked,rf_ready,
    output wire [31:0] diag,
    output wire history_active
);
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] enable_sync;
    reg prior_enabled;
    (* SHREG_EXTRACT="NO" *) reg [14:0] captured,delayed,candidate;
    always @(posedge clk) begin
        if(!rst_n) begin
            enable_sync<=0;
            prior_enabled<=0;
        end else begin
            enable_sync<={enable_sync[0],enable};
            prior_enabled<=enable_sync[1];
        end
        captured<={sample_valid,ctrl_in,channel,tx_locked,rx_locked,rf_ready};
        delayed<=captured;
        candidate<=delayed;
    end

    // Commit sample N only if grant was also observed at N+1, beyond the asynchronous park edge.
    wire new_task=enable_sync[1] && !prior_enabled;
    wire [31:0] retained;
    assign history_active=enable_sync[1];
    // A fast request can capture the same edge that clears the preceding task.
    assign diag=new_task ? 32'd0 : retained;
    br_slot_observer history(
        .clk(clk),.rst_n(rst_n && !new_task),.enable(prior_enabled && enable_sync[1]),
        .sample_valid(candidate[14]),.ctrl_in(candidate[13:10]),.channel(candidate[9:3]),
        .tx_locked(candidate[2]),.rx_locked(candidate[1]),.rf_ready(candidate[0]),.diag(retained));
endmodule
`default_nettype wire
