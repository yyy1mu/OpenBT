`timescale 1ns/1ps
`default_nettype none
module br_inquiry_response #(
    parameter integer SLOT_SAMPLES=19200, STAGE_AHEAD=8
) (
    input wire clk,rst_n,enable,cancel,sample_gap,adc_valid,
    input wire [63:0] adc_tick,
    input wire [27:0] native_clock,
    input wire listen,id_seen,
    input wire [4:0] offset,scan_x,id_x,
    input wire [6:0] scan_channel,id_channel,
    input wire [63:0] id_tick,local_dac,
    input wire [23:0] local_cod,local_nap_uap,
    input wire [1:0] sr,
    input wire dac_valid,rf_ready,tx_ready,tx_drained,
    input wire [63:0] dac_tick,drained_tick,
    input wire [6:0] active_channel,
    output wire response_owned,response_tune,
    output reg [6:0] response_channel,
    output reg [4:0] response_x,
    output reg [27:0] id_clkn,
    output wire [63:0] start_tick,
    output wire valid,last,previous_bit,current_bit,following_bit,flush,done,aborted,
    output wire [$clog2(SLOT_SAMPLES+625)-1:0] symbol_phase
);
    localparam IDLE=0,MAP=1,CHANNEL=2,ISSUE=3,TX=4;
    reg [2:0] state,wait_count;
    reg [63:0] stamp,dac;
    reg [23:0] cod,nap_uap;
    reg [1:0] repetition;
    reg [4:0] rx_x,shift;
    reg failed;
    wire mapped,rejected,tx_done,tx_aborted;
    wire [63:0] mapped_tick;
    wire [27:0] mapped_clock;
    wire [4:0] mapped_x=mapped_clock[16:12]+shift;
    wire [5:0] tag;
    wire [6:0] channel;
    wire live=rst_n && enable && !cancel && !sample_gap;
    wire take=live && state==IDLE && listen && id_seen;
    assign response_owned=rst_n && state!=IDLE;
    assign response_tune=live && (state==ISSUE || state==TX);
    assign done=live && state==TX && tx_done;
    assign aborted=rst_n && (failed || (live && state==TX && tx_aborted));

    br_inquiry_clock #(.HALF_SLOT_SAMPLES(SLOT_SAMPLES/2),.CLOCKS_PER_SAMPLE(2)) mapper(
        .clk(clk),.rst_n(rst_n),.enable(enable && !cancel),.sample_valid(adc_valid),
        .sample_gap(sample_gap),.sample_tick(adc_tick),.native_clock(native_clock),
        .id_seen(take),.id_tick(id_tick),.mapped(mapped),.rejected(rejected),
        .mapped_tick(mapped_tick),.id_clkn(mapped_clock));
    br_page_channel reply(.clk(clk),.address(28'h09e8b33),.phase(response_x),.reply(1'b1),
        .phase_tag(tag),.channel(channel),.next_phase_tag(),.next_channel());
    br_inquiry_tx #(.SLOT_SAMPLES(SLOT_SAMPLES),.STAGE_AHEAD(STAGE_AHEAD)) tx(
        .clk(clk),.rst_n(rst_n),.enable(enable),.request(state==ISSUE && live && dac_valid),
        .cancel(cancel),.sample_valid(dac_valid),.sample_gap(sample_gap),.locked(1'b1),
        .sample_tick(dac_tick),.id_tick(stamp),.id_clkn(id_clkn),.local_dac(dac),
        .response_x(response_x),.sr(repetition),.local_cod(cod),.local_nap_uap(nap_uap),
        .response_channel(response_channel),.active_channel(rf_ready ? active_channel : 7'd127),
        .tx_ready(tx_ready),.tx_drained(tx_drained),.drained_tick(drained_tick),.busy(),
        .valid(valid),.last(last),.previous_bit(previous_bit),.current_bit(current_bit),
        .following_bit(following_bit),.symbol_phase(symbol_phase),.flush(flush),
        .done(tx_done),.aborted(tx_aborted),.start_tick(start_tick));

    always @(posedge clk) begin
        failed<=0;
        if(!rst_n) state<=IDLE;
        else if(!live) begin state<=IDLE;failed<=state!=IDLE;end
        else case(state)
            IDLE: if(take) begin
                if(id_x!=scan_x || id_channel!=scan_channel || id_channel>=79 || sr==3 || local_cod[1:0]!=0)
                    failed<=1;
                else begin
                    stamp<=id_tick;rx_x<=id_x;shift<=offset;
                    dac<=local_dac;cod<=local_cod;nap_uap<=local_nap_uap;repetition<=sr;
                    state<=MAP;wait_count<=2;
                end
            end
            // Consume only the mapper result three edges after this admission.
            MAP: if(wait_count!=0) wait_count<=wait_count-1'b1;
                 else if(!mapped || rejected || mapped_tick!=stamp || mapped_x!=rx_x) begin
                     state<=IDLE;failed<=1;
                 end else begin
                     id_clkn<=mapped_clock;response_x<=rx_x+(&mapped_clock[11:1]);
                     state<=CHANNEL;wait_count<=5;
                 end
            CHANNEL: if(wait_count!=0) wait_count<=wait_count-1'b1;
                     else if(tag!={response_x,1'b1} || channel>=79) begin state<=IDLE;failed<=1;end
                     else begin response_channel<=channel;state<=ISSUE;wait_count<=1;end
            ISSUE: if(dac_valid) state<=TX;
                   else if(wait_count==0) begin state<=IDLE;failed<=1;end
                   else wait_count<=0;
            TX: if(tx_done || tx_aborted) state<=IDLE;
            default: begin state<=IDLE;failed<=1;end
        endcase
    end
endmodule
`default_nettype wire
