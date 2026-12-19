`timescale 1ns/1ps
`default_nettype none
module br_window_radio #(parameter integer SAMPLE_HZ=30720000, RX_BANK=0, GUARD_SAMPLES=615, DUAL_TUNE=0, GRANT_LOOKAHEAD=0, TX_PAYLOAD_BANK=0,
    RX_LOG_TAPS=(SAMPLE_HZ==50000000 ? 6 : 5)) (
    input wire clk,rst_n,enable,profiles_ready,rx_lock,tx_lock,sample_valid,sample_gap,
    input wire tune,
    input wire [6:0] channel,
    output wire [3:0] ctrl_in,
    output wire [1:0] lock_sample,
    output wire [6:0] active_channel,
    output wire [31:0] side_i,side_q,
    output wire [1:0] side_valid,
    output wire rf_ready,
    input wire [63:0] sample_tick,
    input wire adc_valid_i,adc_valid_q,
    input wire [15:0] adc_i,adc_q,
    output wire rx_valid,
    output wire [63:0] rx_tick,
    output wire [15:0] bb_rx_i,bb_rx_q,
    input wire tx_permit,tx_strobe,
    input wire [63:0] tx_tick,
    input wire [15:0] bb_tx_i,bb_tx_q,
    output wire dac_valid,
    output wire [63:0] dac_tick,
    output wire [15:0] dac_i,dac_q,
    input wire connection_owner, connection_tune,
    input wire [6:0] connection_channel,
    output wire scan_ready, connection_ready,
    input wire next_tune, next_connection_tune,
    input wire [6:0] next_channel, next_connection_channel
);
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] rx_lock_sync,tx_lock_sync;
    always @(posedge clk) begin
        if(!rst_n) begin rx_lock_sync<=0;tx_lock_sync<=0;end
        else begin rx_lock_sync<={rx_lock_sync[0],rx_lock};tx_lock_sync<={tx_lock_sync[0],tx_lock};end
    end
    assign lock_sample={tx_lock_sync[1],rx_lock_sync[1]};
    wire [23:0] phase_step;
    br_window_tuner #(.SAMPLE_HZ(SAMPLE_HZ),.GUARD_SAMPLES(GUARD_SAMPLES),.DUAL_TUNE(DUAL_TUNE),.GRANT_LOOKAHEAD(GRANT_LOOKAHEAD)) tuner(
        .clk(clk),.rst_n(rst_n),.enable(enable),.profiles_ready(profiles_ready),.locks_ok(rx_lock_sync[1] && tx_lock_sync[1]),
        .sample_valid(sample_valid),.tune(tune),.channel(channel),.ctrl_in(ctrl_in),.active_channel(active_channel),
        .phase_step(phase_step),.rf_ready(rf_ready),.connection_owner(connection_owner),.connection_tune(connection_tune),
        .connection_channel(connection_channel),.scan_ready(scan_ready),.connection_ready(connection_ready),
        .next_tune(next_tune),.next_channel(next_channel),.next_connection_tune(next_connection_tune),.next_connection_channel(next_connection_channel));
    wire live=rf_ready && !sample_gap;
    wire rx_allowed=live && adc_valid_i==sample_valid && adc_valid_q==sample_valid;
    wire tx_allowed=live && tx_permit;
    reg rx_run,tx_run,adc_sample,tx_sample;
    reg [23:0] sample_step;
    reg [63:0] adc_tag,tx_tag;
    reg signed [11:0] adc_word_i,adc_word_q,tx_word_i,tx_word_q;
    always @(posedge clk) begin
        rx_run<=rx_allowed;
        tx_run<=tx_allowed;
        adc_sample<=sample_valid;
        tx_sample<=tx_strobe;
        sample_step<=phase_step;
        adc_tag<=sample_tick;
        tx_tag<=tx_tick;
        adc_word_i<=adc_i[11:0]; adc_word_q<=adc_q[11:0];
        tx_word_i<=bb_tx_i[15:4]; tx_word_q<=bb_tx_q[15:4];
    end

    wire mixed_valid,filtered_valid,shifted_valid;
    wire [63:0] mixed_tick;
    wire signed [11:0] mixed_i,mixed_q,filtered_i,filtered_q,shifted_i,shifted_q;
    br_if_mixer #(.DOWNCONVERT(1)) rx(.clk(clk),.rst_n(rst_n),.run(rx_run),.sample_valid(adc_sample),.phase_step(sample_step),
        .sample_tick(adc_tag),.in_i(adc_word_i),.in_q(adc_word_q),.out_valid(mixed_valid),.out_tick(mixed_tick),.out_i(mixed_i),.out_q(mixed_q));
    br_rx_channel_filter #(.LOG_TAPS(RX_LOG_TAPS)) filter(.clk(clk),.rst_n(rst_n),.run(rx_run),
        .sample_valid(mixed_valid),.sample_tick(mixed_tick),.in_i(mixed_i),.in_q(mixed_q),.out_valid(filtered_valid),
        .out_tick(rx_tick),.out_i(filtered_i),.out_q(filtered_q));
    assign rx_valid=rx_allowed && filtered_valid;
    assign bb_rx_i=rx_valid ? {{4{filtered_i[11]}},filtered_i} : 16'd0;
    assign bb_rx_q=rx_valid ? {{4{filtered_q[11]}},filtered_q} : 16'd0;
    generate if(RX_BANK && SAMPLE_HZ==30720000) begin : offset_filters
        genvar k;
        for(k=0;k<2;k=k+1) begin : lane
            localparam [23:0] DELTA=k==0 ? 24'hff8000 : 24'h008000;
            reg [23:0] step;
            always @(posedge clk) step<=phase_step+DELTA;
            wire mv,fv;
            wire [63:0] mt;
            wire signed [11:0] mi,mq,fi,fq;
            br_if_mixer #(.DOWNCONVERT(1)) mix(.clk(clk),.rst_n(rst_n),.run(rx_run),.sample_valid(adc_sample),
                .phase_step(step),.sample_tick(adc_tag),.in_i(adc_word_i),.in_q(adc_word_q),
                .out_valid(mv),.out_tick(mt),.out_i(mi),.out_q(mq));
            br_rx_channel_filter #(.LOG_TAPS(5)) filter(.clk(clk),.rst_n(rst_n),.run(rx_run),
                .sample_valid(mv),.sample_tick(mt),.in_i(mi),.in_q(mq),.out_valid(fv),
                .out_tick(),.out_i(fi),.out_q(fq));
            assign side_valid[k]=rx_allowed && fv;
            assign side_i[k*16+:16]=side_valid[k] ? {{4{fi[11]}},fi} : 16'd0;
            assign side_q[k*16+:16]=side_valid[k] ? {{4{fq[11]}},fq} : 16'd0;
        end
    end else begin : single_filter
        assign {side_valid,side_i,side_q}=66'd0;
    end endgenerate
    br_if_mixer #(.DOWNCONVERT(0)) tx(.clk(clk),.rst_n(rst_n),.run(tx_run),.sample_valid(tx_sample),.phase_step(sample_step),
        .sample_tick(tx_tag),.in_i(tx_word_i),.in_q(tx_word_q),.out_valid(shifted_valid),.out_tick(dac_tick),.out_i(shifted_i),.out_q(shifted_q));
    assign dac_valid=tx_allowed && shifted_valid;
    assign dac_i=TX_PAYLOAD_BANK || dac_valid ? {shifted_i,4'd0} : 16'd0;
    assign dac_q=TX_PAYLOAD_BANK || dac_valid ? {shifted_q,4'd0} : 16'd0;
endmodule
`default_nettype wire
