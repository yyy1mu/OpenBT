`timescale 1ns/1ps
`default_nettype none
// Pair with the registered scan input of br_page_iq_rx and br_rx_tick_cadence.
// GIAC ID and longer packets share the same first 68 symbols. Require a
// quiet symbol after two symbols of settling before reporting a short ID.
module br_inquiry_id #(parameter integer SLOT_SAMPLES=19200) (
    input wire clk,rst_n,enable,locked,tick_source_ok,
    input wire sample_valid,adc_valid_i,adc_valid_q,sample_below_level,sample_tick_adjacent,
    input wire [6:0] active_channel,scan_channel,
    input wire [4:0] scan_x,
    input wire candidate,
    input wire [63:0] candidate_tick,
    output wire scan_window,id_seen,
    output wire [63:0] scan_word,
    output reg [63:0] id_tick,
    output reg [6:0] id_channel,
    output reg [4:0] id_x
);
    localparam integer SETTLE=(2*SLOT_SAMPLES+624)/625;
    localparam integer END_GUARD=SETTLE+(SLOT_SAMPLES+624)/625;
    reg [$clog2(END_GUARD+1)-1:0] count;
    reg [11:0] prior;
    reg tracking,expect_sample,pending,accepted;
    wire tuned=active_channel==scan_channel && scan_channel<79 && prior=={scan_x,scan_channel};
    wire aligned=sample_valid==adc_valid_i && sample_valid==adc_valid_q;
    wire continuous=!tracking || (sample_valid==expect_sample && (!sample_valid || sample_tick_adjacent));
    assign scan_window=rst_n && enable && locked && tick_source_ok && tuned && aligned && continuous;
    assign scan_word=64'h4e7a2cce331a3ae2;
    assign id_seen=accepted && scan_window;
    always @(posedge clk) begin
        prior<={scan_x,scan_channel};
        expect_sample<=!sample_valid;
        accepted<=0;
        if(!scan_window) begin tracking<=0;pending<=0;end
        else begin
            if(sample_valid) tracking<=1;
            if(candidate && tracking && !pending) begin
                id_tick<=candidate_tick;id_channel<=scan_channel;id_x<=scan_x;
                pending<=1;count<=0;
            end else if(pending && sample_valid) begin
                count<=count+1'b1;
                if(count>=SETTLE && !sample_below_level) pending<=0;
                else if(count==END_GUARD-1) begin pending<=0;accepted<=1;end
            end
        end
    end
endmodule
`default_nettype wire
