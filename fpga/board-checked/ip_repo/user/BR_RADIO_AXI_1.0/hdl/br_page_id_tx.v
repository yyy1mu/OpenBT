`timescale 1ns/1ps
`default_nettype none
module br_page_id_tx #(parameter integer HALF_SLOT_SAMPLES=15625, STAGE_AHEAD=0, PIPELINE_ARM=0, CACHE_DAC_EPOCH=0, STROBE_INDEPENDENT_ARM=0) (
    input wire clk, rst_n, enable, sample_valid, sample_gap, fhs_start, first_id, locked,
    input wire [63:0] sample_tick, anchor_tick, local_dac,
    input wire page_tx_ready, tx_drained,
    input wire [63:0] drained_tick,
    output wire id_valid, id_bit, id_last, connection_allowed, connection_phase,
    output wire following_bit,reset_phase,first_id_done,
    output reg previous_bit,
    output reg [$clog2(2*HALF_SLOT_SAMPLES+625)-1:0] phase,
    output reg [63:0] id_start_tick,
    input wire adc_valid,
    input wire [63:0] adc_tick,held_tick,
    output wire connection_tick_ok,waiting_first_drain
);
    localparam integer SLOT_SAMPLES=2*HALF_SLOT_SAMPLES;
    localparam integer PHASE_WIDTH=$clog2(SLOT_SAMPLES+625);
    // Bit 3 identifies DRAIN directly at the tagged DAC completion.
    localparam [3:0] IDLE=0, ARMED=1, SEND=2, DRAIN=8, CONNECTION=4;
    localparam [3:0] CAPTURE_AGE=5, CHECK_AGE=6, COMMIT_AGE=7;
    reg [3:0] state;
    reg sending_first;
    reg [63:0] expected_tick;
    reg [67:0] bits;
    reg [6:0] bit_index;
    wire [3:0] request_state;
    wire age_ok,at_issue,at_timeout;
    generate if (PIPELINE_ARM) begin : staged_age
        localparam integer TAG_WIDTH=$clog2(SLOT_SAMPLES+1);
        reg [TAG_WIDTH-1:0] issue_tick,timeout_tick;
        reg upper_ok,within_slot;
        reg [32:0] low_delta;
        reg [31:0] high_delta;
        reg [63:0] frozen_request_tick;
        wire [63:0] age_expected=STROBE_INDEPENDENT_ARM ? frozen_request_tick : expected_tick;
        always @(posedge clk) if(fhs_start && sample_valid) frozen_request_tick<=sample_tick+1'b1;
        // The window DAC leaves three radio clocks between sample strobes.
        // start - (request + 1) is in [STAGE_AHEAD, SLOT_SAMPLES) for a timely ID.
        always @(posedge clk) begin
            low_delta<={1'b0,id_start_tick[31:0]}-{1'b0,age_expected[31:0]};
            high_delta<=id_start_tick[63:32]-age_expected[63:32];
            upper_ok<=high_delta=={31'd0,low_delta[32]};
            within_slot<=low_delta[31:0]>=STAGE_AHEAD+(STROBE_INDEPENDENT_ARM ? 2 : 0) && low_delta[31:0]<SLOT_SAMPLES;
            issue_tick<=id_start_tick[TAG_WIDTH-1:0]-STAGE_AHEAD;
            timeout_tick<=id_start_tick[TAG_WIDTH-1:0]+SLOT_SAMPLES;
        end
        assign request_state=CAPTURE_AGE;
        assign age_ok=upper_ok && within_slot;
        // Each wait is at most one slot. The full timestamp gap check cancels on a jump.
        assign at_issue=sample_tick[TAG_WIDTH-1:0]==issue_tick;
        assign at_timeout=sample_tick[TAG_WIDTH-1:0]==timeout_tick;
    end else begin : direct_age
        assign request_state=sample_tick-anchor_tick<SLOT_SAMPLES-STAGE_AHEAD ? ARMED : IDLE;
        assign age_ok=1'b0;
        assign at_issue=sample_tick==id_start_tick-STAGE_AHEAD;
        assign at_timeout=sample_tick==id_start_tick+SLOT_SAMPLES;
    end endgenerate
    wire [PHASE_WIDTH-1:0] advance=phase+625;
    wire symbol_end=advance>=SLOT_SAMPLES;
    wire mismatch;
    generate if(CACHE_DAC_EPOCH) begin : dac_epoch
        br_page_dac_epoch_match epoch_match(.clk(clk),.adc_valid(adc_valid),.adc_tick(adc_tick),.held_tick(held_tick),
            .expected_tick(expected_tick),.mismatch(mismatch));
    end else begin : dac_tick_direct
        assign mismatch=sample_tick!=expected_tick;
    end endgenerate
    wire missed_tick=sample_valid && mismatch;
    wire gap=state!=IDLE && missed_tick;
    wire live=rst_n && enable && !sample_gap && !gap && !fhs_start;
    wire due=state==ARMED && at_issue;
    // The ID start timestamp is fixed before its first symbol. Keep a local copy for matching the DAC receipt.
    reg [63:0] expected_drain_tag;
    always @(posedge clk) expected_drain_tag<=id_start_tick;
    (* keep = "true" *) wire [3:0] tag_match;
    genvar group_index;
    generate for(group_index=0;group_index<4;group_index=group_index+1) begin : drain_tag
        assign tag_match[group_index]=drained_tick[16*group_index+:16]==expected_drain_tag[16*group_index+:16];
    end endgenerate
    wire drained=tx_drained && (&tag_match);
    assign waiting_first_drain=sending_first && state[3] && (&tag_match);
    assign first_id_done=live && locked && sending_first && drained && (state==DRAIN || id_last);
    assign id_valid=live && locked && sample_valid && page_tx_ready && (due || state==SEND);
    assign id_bit=bits[0];
    assign id_last=id_valid && bit_index==67 && symbol_end;
    assign connection_phase=state==CONNECTION;
    assign connection_tick_ok=connection_phase && !missed_tick;
    assign connection_allowed=live && locked && connection_phase;
    assign following_bit=bit_index==67 ? bits[0] : bits[1];
    assign reset_phase=!live || state==IDLE;
    wire state_cancel=!rst_n || !enable || sample_gap || gap;
    wire tx_armed=locked && page_tx_ready;
    wire end_symbol=bit_index==67 && symbol_end;
    wire [3:0] post_symbol=drained ? (sending_first ? IDLE : CONNECTION) : DRAIN;
    always @(posedge clk) begin
        if (state_cancel) state<=IDLE;
        else if (fhs_start) state<=sample_valid ? request_state : IDLE;
        else if (sending_first && !locked) state<=IDLE;
        else case (state)
            CAPTURE_AGE: state<=sample_valid && !STROBE_INDEPENDENT_ARM ? IDLE : CHECK_AGE;
            CHECK_AGE: state<=sample_valid && (!STROBE_INDEPENDENT_ARM || at_issue) ? IDLE : COMMIT_AGE;
            COMMIT_AGE: state<=(!sample_valid || (STROBE_INDEPENDENT_ARM && !at_issue)) && age_ok ? ARMED : IDLE;
            ARMED: if (sample_valid && at_issue) state<=tx_armed ? (end_symbol ? post_symbol : SEND) : IDLE;
            SEND: if (!tx_armed) state<=IDLE;
                  else if (sample_valid && end_symbol) state<=post_symbol;
            DRAIN: if (!locked || (sample_valid && at_timeout)) state<=IDLE;
                   else if (drained) state<=sending_first ? IDLE : CONNECTION;
            CONNECTION: if (!locked) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
    always @(posedge clk) begin
        if (!state_cancel) begin
            if (fhs_start) begin
                sending_first<=first_id;
                id_start_tick<=anchor_tick+SLOT_SAMPLES;
                expected_tick<=sample_tick+1'b1;
                bits<={local_dac,~local_dac[0],local_dac[0],~local_dac[0],local_dac[0]};
                previous_bit<=local_dac[0];
                bit_index<=0;
                phase<=0;
            end else if (!(sending_first && !locked)) begin
                if (sample_valid) expected_tick<=sample_tick+1'b1;
                if (id_valid) begin
                    phase<=symbol_end ? advance-SLOT_SAMPLES : advance;
                    if (symbol_end) begin
                        previous_bit<=bits[0];
                        bits<=bits>>1;
                        bit_index<=bit_index+1'b1;
                    end
                end
            end
        end
    end
endmodule
module br_page_dac_epoch_match (
    input wire clk,adc_valid,
    input wire [63:0] adc_tick,held_tick,expected_tick,
    output wire mismatch
);
    wire current_mismatch=adc_tick!=expected_tick;
    reg held_mismatch;
    always @(posedge clk) held_mismatch<=adc_valid ? current_mismatch : held_tick!=expected_tick;
    assign mismatch=adc_valid ? current_mismatch : held_mismatch;
endmodule
`default_nettype wire
