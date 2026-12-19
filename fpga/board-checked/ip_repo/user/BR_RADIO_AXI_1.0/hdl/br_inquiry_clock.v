`timescale 1ns/1ps
`default_nettype none
// The ADC strobe samples the pre-edge page CLKN. A qualified GIAC timestamp
// must be in the most recent contiguous half slot of raw sample history.
module br_inquiry_clock #(
    parameter integer HALF_SLOT_SAMPLES=9600, CLOCKS_PER_SAMPLE=2
) (
    input wire clk,rst_n,enable,sample_valid,sample_gap,id_seen,
    input wire [63:0] sample_tick,id_tick,
    input wire [27:0] native_clock,
    output wire mapped,rejected,
    output reg [27:0] id_clkn,
    output reg [63:0] mapped_tick
);
    localparam integer W=$clog2(HALF_SLOT_SAMPLES+1);
    reg [$clog2(CLOCKS_PER_SAMPLE)-1:0] wait_clocks;
    reg [W-1:0] history,span,limit,current_count;
    reg [27:0] last_clock,snapshot;
    reg [63:0] last_tick,expected_tick,request_tick,age,result_tick;
    reg request,compare,report,admitted,coherent,accepted;
    wire tracking=history!=0;
    wire changed=native_clock!=last_clock;
    wire cadence_fault=tracking && sample_valid!=(wait_clocks==0);
    wire stamp_fault=tracking && sample_valid && (sample_tick!=expected_tick ||
        (changed ? native_clock!=last_clock+28'd1 : span==HALF_SLOT_SAMPLES));
    wire live=rst_n && enable && !sample_gap && !cadence_fault && !stamp_fault;
    assign mapped=rst_n && report && accepted && live;
    assign rejected=rst_n && report && (!accepted || !live);
    always @(posedge clk) begin
        if(!live) begin history<=0;span<=0;wait_clocks<=0;end
        else if(sample_valid) begin
            if(history<HALF_SLOT_SAMPLES) history<=history+1'b1;
            span<=!tracking || changed ? 1 : span+1'b1;
            wait_clocks<=CLOCKS_PER_SAMPLE-1;
        end else if(tracking) wait_clocks<=wait_clocks-1'b1;
        if(sample_valid) begin
            last_tick<=sample_tick;
            expected_tick<=sample_tick+1'b1;
            last_clock<=native_clock;
        end
        request<=rst_n && id_seen;
        compare<=rst_n && request;
        report<=rst_n && compare;
        admitted<=live;
        request_tick<=id_tick;
        coherent<=admitted && live;
        age<=last_tick-request_tick;
        limit<=history;
        current_count<=span;
        snapshot<=last_clock;
        result_tick<=request_tick;
        accepted<=coherent && live && age<limit;
        id_clkn<=age[W-1:0]<current_count ? snapshot : snapshot-1'b1;
        mapped_tick<=result_tick;
    end
endmodule
`default_nettype wire
