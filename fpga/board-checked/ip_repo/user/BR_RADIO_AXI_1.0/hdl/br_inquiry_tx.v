`timescale 1ns/1ps
`default_nettype none
// request is a qualified GIAC event on the DAC strobe. Both ID clocks refer
// to its first symbol. The response channel and X include the scan offset.
module br_inquiry_tx #(
    parameter integer SLOT_SAMPLES=19200, STAGE_AHEAD=8, MAX_DRAIN_SAMPLES=96
) (
    input wire clk,rst_n,enable,request,cancel,sample_valid,sample_gap,locked,
    input wire [63:0] sample_tick,id_tick,local_dac,
    input wire [27:0] id_clkn,
    input wire [4:0] response_x,
    input wire [1:0] sr,
    input wire [23:0] local_cod,local_nap_uap,
    input wire [6:0] response_channel,active_channel,
    input wire tx_ready,tx_drained,
    input wire [63:0] drained_tick,
    output wire busy,valid,last,previous_bit,current_bit,following_bit,flush,
    output wire [$clog2(SLOT_SAMPLES+625)-1:0] symbol_phase,
    output reg done,aborted,
    output reg [63:0] start_tick
);
    localparam IDLE=0,CHECK=1,WAIT_DUE=2,SEND=3,DRAIN=4;
    localparam integer ISSUE_DELAY=SLOT_SAMPLES-STAGE_AHEAD;
    localparam integer TW=$clog2(SLOT_SAMPLES+1);
    reg [2:0] state;
    reg [63:0] expected_tick,age;
    reg [TW-1:0] issue_tick;
    reg [6:0] channel;
    reg expect_sample;
    reg [$clog2(MAX_DRAIN_SAMPLES+1)-1:0] remaining;
    wire [27:0] response_clock=id_clkn+28'd2;
    wire live=rst_n && enable && locked && !cancel && !sample_gap;
    wire admit=state==IDLE && request && live && sample_valid &&
               sr!=3 && local_cod[1:0]==0 && response_channel<79;
    wire bad_time=(sample_valid!=expect_sample) || (sample_valid && sample_tick!=expected_tick);
    wire due=state==WAIT_DUE && sample_valid && sample_tick[TW-1:0]==issue_tick;
    wire need_rf=due || state==SEND || state==DRAIN;
    wire expired=state==CHECK && age>=ISSUE_DELAY;
    assign busy=state!=IDLE;
    // The sink's ready depends on flush. Keep its return path out of this gate.
    assign flush=!busy || !live || bad_time || expired || (need_rf && active_channel!=channel);
    wire stop=(busy && flush) || (need_rf && !tx_ready);
    br_fhs_tx #(.SLOT_SAMPLES(SLOT_SAMPLES)) encoder(
        .clk(clk),.rst_n(rst_n),.request(admit),.cancel(stop),.start(due),
        .sample_valid(sample_valid),.sample_gap(sample_gap),.tx_ready(tx_ready),
        .inquiry(1'b1),.eir(1'b0),.sr(sr),.lt_addr(3'd0),.phase(response_x),
        .local_cod(local_cod),.local_nap_uap(local_nap_uap),.tx_clk27_2(response_clock[27:2]),
        .peer_uap(8'd0),.local_dac(local_dac),.peer_dac(64'd0),.busy(),.prepared(),
        .valid(valid),.last(last),.previous_bit(previous_bit),.current_bit(current_bit),
        .following_bit(following_bit),.symbol_phase(symbol_phase));

    always @(posedge clk) begin
        if(admit) begin
            age<=sample_tick-id_tick;
            start_tick<=id_tick+SLOT_SAMPLES;
            issue_tick<=id_tick[TW-1:0]+ISSUE_DELAY;
            channel<=response_channel;
        end
        if(sample_valid) expected_tick<=sample_tick+1'b1;
        expect_sample<=!sample_valid;
        done<=0;aborted<=0;
        if(!rst_n) state<=IDLE;
        else if(stop || (due && !valid)) begin state<=IDLE;aborted<=1;end
        else case(state)
            IDLE: if(admit) state<=CHECK; else if(request) aborted<=1;
            CHECK: state<=WAIT_DUE;
            WAIT_DUE: if(due) state<=SEND;
            SEND: if(last) begin state<=DRAIN;remaining<=MAX_DRAIN_SAMPLES;end
            DRAIN: if(tx_drained && drained_tick==start_tick) begin state<=IDLE;done<=1;end
                   else if(sample_valid) begin
                       if(remaining==1) begin state<=IDLE;aborted<=1;end
                       else remaining<=remaining-1'b1;
                   end
            default: begin state<=IDLE;aborted<=1;end
        endcase
    end
endmodule
`default_nettype wire
