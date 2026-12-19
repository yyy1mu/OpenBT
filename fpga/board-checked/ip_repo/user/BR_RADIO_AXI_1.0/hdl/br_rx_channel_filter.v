`timescale 1ns/1ps
`default_nettype none
module br_boxcar_iq #(parameter integer WIDTH=12, LOG_TAPS=5) (
    input wire clk,rst_n,run,sample_valid,
    input wire [63:0] sample_tick,
    input wire signed [WIDTH-1:0] in_i,in_q,
    output wire out_valid,
    output reg [63:0] out_tick,
    output reg signed [WIDTH+LOG_TAPS-1:0] sum_i,sum_q
);
    localparam integer TAPS=1<<LOG_TAPS;
    reg [2*WIDTH-1:0] history[0:TAPS-1];
    reg [LOG_TAPS:0] fill;
    wire full=fill[LOG_TAPS];
    wire signed [WIDTH-1:0] oldest_i=history[TAPS-1][2*WIDTH-1:WIDTH];
    wire signed [WIDTH-1:0] oldest_q=history[TAPS-1][WIDTH-1:0];
    reg signed [WIDTH:0] delta_i,delta_q;
    reg [63:0] delta_tick;
    reg delta_valid,delta_full,valid;
    integer j;
    always @(posedge clk) if(sample_valid) begin
        history[0]<={in_i,in_q};
        for(j=1;j<TAPS;j=j+1) history[j]<=history[j-1];
        delta_i<=in_i-(full ? oldest_i : $signed({WIDTH{1'b0}}));
        delta_q<=in_q-(full ? oldest_q : $signed({WIDTH{1'b0}}));
        delta_tick<=sample_tick;delta_full<=full || fill==TAPS-1;
    end
    always @(posedge clk) begin
        if(!rst_n || !run) begin fill<=0;sum_i<=0;sum_q<=0;valid<=0;delta_valid<=0;end
        else begin
            if(sample_valid && !full) fill<=fill+1'b1;
            delta_valid<=sample_valid;
            valid<=delta_valid && delta_full;
            if(delta_valid) begin sum_i<=sum_i+delta_i;sum_q<=sum_q+delta_q;out_tick<=delta_tick;end
        end
    end
    assign out_valid=rst_n && run && valid;
endmodule

module br_rx_channel_filter #(parameter integer LOG_TAPS=5) (
    input wire clk,rst_n,run,sample_valid,
    input wire [63:0] sample_tick,
    input wire signed [11:0] in_i,in_q,
    output wire out_valid,
    output reg [63:0] out_tick,
    output reg signed [11:0] out_i,out_q
);
    localparam integer GROUP_DELAY=(1<<LOG_TAPS)-1;
    localparam integer SHIFT=2*LOG_TAPS;
    localparam integer SUM_WIDTH=12+SHIFT;
    wire valid_a,valid_b;
    wire [63:0] tick_a,tick_b;
    wire signed [11+LOG_TAPS:0] i_a,q_a;
    wire signed [SUM_WIDTH-1:0] i_b,q_b;
    reg valid;
    br_boxcar_iq #(.WIDTH(12),.LOG_TAPS(LOG_TAPS)) a(.clk(clk),.rst_n(rst_n),.run(run),.sample_valid(sample_valid),
        .sample_tick(sample_tick),.in_i(in_i),.in_q(in_q),.out_valid(valid_a),.out_tick(tick_a),.sum_i(i_a),.sum_q(q_a));
    br_boxcar_iq #(.WIDTH(12+LOG_TAPS),.LOG_TAPS(LOG_TAPS)) b(.clk(clk),.rst_n(rst_n),.run(run),.sample_valid(valid_a),
        .sample_tick(tick_a),.in_i(i_a),.in_q(q_a),.out_valid(valid_b),.out_tick(tick_b),.sum_i(i_b),.sum_q(q_b));
    always @(posedge clk) begin
        valid<=rst_n && run && valid_b;
        out_tick<=tick_b-GROUP_DELAY;
        out_i<=$signed(i_b[SUM_WIDTH-1:SHIFT])+i_b[SHIFT-1];
        out_q<=$signed(q_b[SUM_WIDTH-1:SHIFT])+q_b[SHIFT-1];
    end
    assign out_valid=rst_n && run && valid;
endmodule
`default_nettype wire
