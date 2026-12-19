`timescale 1ns/1ps
`default_nettype none
// Source stages one IQ pair at the preceding paired DAC request. The ADI
// channel registers DMA data before its exported valid. TAIL_SAMPLES is
// board/profile-specific; zero disables BR output until configured.
module br_tx1_output #(parameter integer TAIL_SAMPLES=0, RECEIPT_BANK=0, RADIO_CADENCE=4, SPLIT_TICK_SELECT=0) (
    input wire clk,rst_n,owned,page_rf_ready,cancel,sample_valid,
    input wire [63:0] sample_tick,
    input wire dac_enable_i,dac_enable_q,dac_valid_i,dac_valid_q,
    input wire [15:0] legacy_i,legacy_q,id_i,id_q,
    input wire id_valid,id_last,
    input wire [63:0] id_start_tick,
    output wire ready,word_valid,path_busy,
    output wire [15:0] dac_i,dac_q,
    output wire drained,
    output wire [63:0] drained_tick,
    output wire transport_ready,transport_drained,
    input wire live_tick_selected,
    input wire [63:0] live_tick,held_tick,
    output wire tracking
);
    localparam integer CW=TAIL_SAMPLES>0 ? $clog2(TAIL_SAMPLES+1) : 1;
    reg [CW-1:0] tail;
    reg [1:0] recent;
    reg [15:0] held_i,held_q;
    reg held,last,done;
    reg [63:0] next_tick;
    assign tracking=held || tail!=0;
    wire same_tick;
    generate if (SPLIT_TICK_SELECT) begin : split_tick
        (* keep = "true" *) wire live_match=live_tick==next_tick;
        (* keep = "true" *) wire held_match=held_tick==next_tick;
        assign same_tick=live_tick_selected ? live_match : held_match;
    end else begin : selected_tick
        assign same_tick=sample_tick==next_tick;
    end endgenerate
    wire gap=sample_valid && tracking && !same_tick;
    wire cadence_ok=!(sample_valid && (RADIO_CADENCE==2 ? recent[0] : |recent));
    wire aligned=dac_valid_i==sample_valid && dac_valid_q==sample_valid;
    assign transport_ready=rst_n && owned && TAIL_SAMPLES>0 && dac_enable_i && dac_enable_q && cadence_ok && aligned && !gap;
    assign ready=transport_ready && page_rf_ready && !cancel;
    wire accept_tag=ready && sample_valid && id_valid;
    assign word_valid=ready && held;
    assign path_busy=tracking || accept_tag;
    assign dac_i=word_valid ? held_i : 16'd0;
    assign dac_q=word_valid ? held_q : 16'd0;
    assign drained=done && ready;
    // done follows a sample strobe, so another strobe here would violate cadence.
    assign transport_drained=done && rst_n && owned && TAIL_SAMPLES>0 && dac_enable_i && dac_enable_q &&
        !sample_valid && !dac_valid_i && !dac_valid_q;
    generate if (RECEIPT_BANK) begin : staged_receipt
        br_tx1_receipt buffer(.clk(clk),.commit(accept_tag),.offered(id_start_tick),.active_tag(drained_tick));
    end else begin : direct_receipt
        reg [63:0] receipt;
        always @(posedge clk) if(accept_tag) receipt<=id_start_tick;
        assign drained_tick=receipt;
    end endgenerate
    always @(posedge clk) if(sample_valid) next_tick<=sample_tick+1'b1;
    always @(posedge clk) begin
        if (!rst_n) recent<=0;
        else recent<={recent[0],sample_valid};
        done<=0;
        if (!ready) begin
            held<=0;
            last<=0;
            tail<=0;
        end else if(sample_valid) begin
            held<=id_valid;
            last<=id_valid && id_last;
            if(id_valid) begin
                held_i<=id_i;
                held_q<=id_q;
            end
            if(held && last) tail<=TAIL_SAMPLES;
            else if(tail!=0) begin
                tail<=tail-1'b1;
                done<=tail==1;
            end
        end
    end
endmodule
module br_tx1_receipt (
    input wire clk,commit,
    input wire [63:0] offered,
    output wire [63:0] active_tag
);
    reg selected=0;
    reg [63:0] tag0,tag1;
    always @(posedge clk) begin
        if(commit) selected<=!selected;
        if(selected) tag0<=offered;
        else tag1<=offered;
    end
    assign active_tag=selected ? tag1 : tag0;
endmodule
`default_nettype wire
