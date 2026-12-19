`timescale 1ns/1ps
`default_nettype none
// anchor_tick timestamps the first sample. A validated retrospective start
// arrives within the same slot; unsigned subtraction also handles tick wrap.
module br_fhs_clock #(
    parameter integer HALF_SLOT_SAMPLES = 15625, MAX_UNOBSERVED_PAIRS = 64, RECOVERY_PAIRS = 0, CACHE_PREVIEW_BOUNDARY = 0, CACHE_PHASE_GEOMETRY = 0, PHASE_WORKER_CDC = 0
) (
    input wire clk, rst_n, enable,
    input wire sample_valid, sample_gap,
    input wire [63:0] sample_tick, anchor_tick,
    input wire fhs_start, fhs_verified,
    input wire [25:0] fhs_clk27_2,
    input wire slot_phase,
    input wire observe, observe_begin, ctrl_clk, ctrl_rstn, worker_rf_ready,
    input wire [27:0] observed_tag,
    input wire [63:0] observed_tick,
    output wire rx_preview,
    output wire [63:0] rx_edge_tick,
    output reg sync_updated,sync_expired,
    output reg recovering, sync_recovered,
    output reg locked, slot_start,
    output wire pair_advance,pair_replace,
    output wire [25:0] pair_replacement,
    output reg [27:0] native_clock, upcoming_clock,
    output wire preview_candidate
);
    localparam integer SLOT=2*HALF_SLOT_SAMPLES;
    localparam integer WINDOW=(10*SLOT+624)/625, MAX_SLEW=(SLOT+624)/625;
    localparam integer RECOVERY_WINDOW=(20*SLOT+624)/625, CONSISTENCY=(2*SLOT+624)/625;
    localparam integer WIDTH=$clog2(HALF_SLOT_SAMPLES+RECOVERY_WINDOW+1);
    localparam integer REC_COUNT_WIDTH=RECOVERY_PAIRS>1 ? $clog2(RECOVERY_PAIRS) : 1;
    reg [REC_COUNT_WIDTH-1:0] recovery_pairs_elapsed;
    reg have_candidate,confirmed;
    reg [27:0] candidate_tag;
    reg signed [WIDTH:0] candidate_offset;
    localparam integer COUNT_WIDTH=MAX_UNOBSERVED_PAIRS>1 ? $clog2(MAX_UNOBSERVED_PAIRS) : 1;
    localparam [WIDTH-1:0] NORMAL_END=HALF_SLOT_SAMPLES-1;
    reg correction_valid;
    reg [WIDTH-1:0] candidate_end;
    wire [WIDTH-1:0] corrected_end=correction_valid ? candidate_end : NORMAL_END;
    reg [COUNT_WIDTH-1:0] pairs_without_update;
    reg edge_known,consumed;
    reg [63:0] central_edge;
    reg [WIDTH-1:0] sample_in_half;
    reg pending, second_half;
    reg [63:0] expected_tick;
    wire running = pending || locked || recovering;
    wire final_half=(locked || recovering) && native_clock[1:0]==3;
    wire half_boundary=sample_in_half==(final_half ? corrected_end : NORMAL_END);
    wire discontinuity = sample_valid && running && sample_tick != expected_tick;

    wire [63:0] age=sample_tick-anchor_tick;
    wire timely=age<2*HALF_SLOT_SAMPLES;
    wire past_half=age>=HALF_SLOT_SAMPLES;
    wire next_central=sample_valid && final_half && half_boundary;
    wire expire=locked && next_central && pairs_without_update==MAX_UNOBSERVED_PAIRS-1;
    localparam integer PREVIEW_SAMPLES=(14*SLOT+624)/625;
    localparam integer REC_PREVIEW=(24*SLOT+624)/625;
    localparam [WIDTH-1:0] NORMAL_LEAD=PREVIEW_SAMPLES, RECOVERY_LEAD=REC_PREVIEW;
    wire [WIDTH-1:0] lead_samples=recovering ? RECOVERY_LEAD : NORMAL_LEAD;
    wire restore=next_central && recovering && confirmed;
    wire abandon=next_central && recovering && !confirmed && recovery_pairs_elapsed==RECOVERY_PAIRS-1;
    wire preview_context=rst_n && enable && !fhs_start && !discontinuity &&
        sample_valid && final_half && (recovering ? (confirmed || recovery_pairs_elapsed!=RECOVERY_PAIRS-1) : pairs_without_update!=MAX_UNOBSERVED_PAIRS-1);
    wire legacy_preview_at=corrected_end>=lead_samples && sample_in_half==corrected_end-lead_samples;
    wire preview_at;
    assign preview_candidate=preview_context && preview_at;
    assign rx_preview=!sample_gap && preview_candidate;
    assign rx_edge_tick=sample_tick+lead_samples;
    localparam integer PHASE_BITS=$clog2(RECOVERY_WINDOW+1), AGE_BITS=$clog2(SLOT);
    wire [PHASE_BITS:0] phase_delta;
    wire phase_forward, phase_backward;
    br_clock_tick_delta #(.BITS(PHASE_BITS)) phase_distance (
        .later(observed_tick), .earlier(central_edge), .delta(phase_delta),
        .forward_near(phase_forward), .backward_near(phase_backward));
    wire [PHASE_BITS-1:0] late_limit=recovering ? RECOVERY_WINDOW : WINDOW;
    wire [PHASE_BITS-1:0] early_limit=recovering ? -RECOVERY_WINDOW : -WINDOW;
    wire raw_phase_in_window=(phase_forward && phase_delta[PHASE_BITS-1:0]<=late_limit) ||
                         (phase_backward && phase_delta[PHASE_BITS-1:0]>=early_limit);
    wire signed [WIDTH:0] raw_offset=$signed(phase_delta);
    function [WIDTH-1:0] correction_end(input signed [WIDTH:0] off, input in_recovery);
        reg [WIDTH:0] magnitude;
        reg [WIDTH-1:0] correction;
        begin
            magnitude=off[WIDTH] ? -off : off;
            correction=(magnitude>>1)>MAX_SLEW ? MAX_SLEW : magnitude>>1;
            correction_end=in_recovery ? NORMAL_END+off[WIDTH-1:0] :
                off[WIDTH] ? NORMAL_END-correction : NORMAL_END+correction;
        end
    endfunction
    wire signed [WIDTH:0] offset;
    wire [WIDTH-1:0] observation_end;
    wire phase_in_window;
    wire worker_ready;
    generate if(PHASE_WORKER_CDC) begin : geometry_worker
        wire worker_phase_ok;
        br_phase_worker_cdc #(.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),.WIDTH(WIDTH),.SPLIT_WORK_DATA(1)) worker(
            .rf_clk(clk),.ctrl_clk(ctrl_clk),.rf_rstn(worker_rf_ready),.ctrl_rstn(ctrl_rstn),
            .live(enable && edge_known && (locked || recovering)),
            .cancel(sample_gap || fhs_start || discontinuity || next_central),
            .capture(observe_begin),.mode(recovering),.packet(observed_tick),.edge_stamp(central_edge),
            .ready(worker_ready),.phase_ok(worker_phase_ok),.offset(offset),.corrected_end(observation_end));
        assign phase_in_window=worker_phase_ok;
    end else if(CACHE_PHASE_GEOMETRY) begin : geometry_cache
        assign worker_ready=1'b0;
        reg [128:0] stage_key,ready_key;
        reg [1:0] stage_valid;
        reg stage_phase_ok,ready_phase_ok;
        reg signed [WIDTH:0] stage_offset,ready_offset;
        reg [WIDTH-1:0] ready_end;
        wire [128:0] geometry_key={recovering,observed_tick,central_edge};
        always @(posedge clk) begin
            if(!rst_n || !enable || sample_gap || fhs_start) stage_valid<=0;
            else stage_valid<={stage_valid[0],1'b1};
            stage_key<=geometry_key;
            stage_offset<=raw_offset;
            stage_phase_ok<=raw_phase_in_window;
            ready_key<=stage_key;
            ready_offset<=stage_offset;
            ready_phase_ok<=stage_phase_ok;
            ready_end<=correction_end(stage_offset,stage_key[128]);
        end
        assign phase_in_window=stage_valid[1] && ready_phase_ok && ready_key==geometry_key;
        assign offset=ready_offset;
        assign observation_end=ready_end;
    end else begin : geometry_live
        assign worker_ready=1'b0;
        assign phase_in_window=raw_phase_in_window;
        assign offset=raw_offset;
        assign observation_end=correction_end(raw_offset,recovering);
    end endgenerate
    wire [AGE_BITS:0] observation_age;
    wire age_forward;
    br_clock_tick_delta #(.BITS(AGE_BITS)) report_age (
        .later(sample_tick), .earlier(observed_tick), .delta(observation_age),
        .forward_near(age_forward), .backward_near());
    wire same_central_slot=!native_clock[1] && observed_tag=={native_clock[27:1],1'b0};
    wire before_reply=!(sample_valid && native_clock[0] && half_boundary);
    wire timely_observation=age_forward && (recovering ? (!native_clock[0] && observation_age<HALF_SLOT_SAMPLES) :
        (before_reply && observation_age<SLOT));
    wire observation_context=observe && edge_known && !consumed && same_central_slot && timely_observation;
    wire good_observation=observation_context && phase_in_window;
    wire signed [WIDTH+1:0] change_in_offset=$signed(offset[WIDTH:0])-candidate_offset;
    wire consistent=have_candidate && observed_tag==candidate_tag+28'd4 &&
        change_in_offset>=-CONSISTENCY && change_in_offset<=CONSISTENCY;
    wire clear_clock=!rst_n || !enable || sample_gap || discontinuity;
    generate if(CACHE_PREVIEW_BOUNDARY) begin : preview_boundary
        localparam [WIDTH:0] NORMAL_PREVIEW_POS={1'b0,NORMAL_END}-{1'b0,NORMAL_LEAD};
        localparam [WIDTH:0] RECOVERY_PREVIEW_POS={1'b0,NORMAL_END}-{1'b0,RECOVERY_LEAD};
        reg [WIDTH:0] tracking_pos,recovery_pos;
        always @(posedge clk) begin
            if(!correction_valid) begin
                tracking_pos<={1'b0,observation_end}-{1'b0,NORMAL_LEAD};
                recovery_pos<={1'b0,observation_end}-{1'b0,RECOVERY_LEAD};
            end
        end
        wire [WIDTH:0] chosen=correction_valid ? (recovering ? recovery_pos : tracking_pos) :
            (recovering ? RECOVERY_PREVIEW_POS : NORMAL_PREVIEW_POS);
        assign preview_at=!chosen[WIDTH] && sample_in_half==chosen[WIDTH-1:0];
    end else begin : preview_live
        assign preview_at=legacy_preview_at;
    end endgenerate
    always @(posedge clk) begin
        if(!correction_valid) candidate_end<=observation_end;
        sync_updated<=0; sync_expired<=0; sync_recovered<=0;
        if(clear_clock || fhs_start || (!locked && !recovering) || abandon) begin
            edge_known<=0; consumed<=0; correction_valid<=0; pairs_without_update<=0;
            recovery_pairs_elapsed<=0; have_candidate<=0; confirmed<=0;
        end else if(next_central) begin
            central_edge<=sample_tick; edge_known<=1; consumed<=0; correction_valid<=0;
            if(expire) begin
                sync_expired<=1; pairs_without_update<=0; recovery_pairs_elapsed<=0;
                have_candidate<=0; confirmed<=0;
            end else if(restore) begin
                sync_recovered<=1; pairs_without_update<=0; have_candidate<=0; confirmed<=0;
            end else if(recovering) recovery_pairs_elapsed<=recovery_pairs_elapsed+1'b1;
            else pairs_without_update<=pairs_without_update+1'b1;
        end else if(recovering && good_observation) begin
            consumed<=1; have_candidate<=1;
            candidate_tag<=observed_tag; candidate_offset<=offset[WIDTH:0];
            if(consistent) begin
                confirmed<=1;
                correction_valid<=1;
            end
        end else if(locked && good_observation) begin
            // Slew only the half-slot after the Peripheral reply. Its already
            // scheduled first sample and the 28-bit clock sequence stay intact.
            correction_valid<=1;
            pairs_without_update<=0; consumed<=1; sync_updated<=1;
        end
    end
    wire clear_native=clear_clock || (!fhs_start && (abandon || (expire && RECOVERY_PAIRS==0)));
    wire reload_native=sample_valid && (fhs_start ||
        (running && !locked && !recovering && !(half_boundary && second_half) && fhs_verified));
    assign pair_advance=!clear_native && !fhs_start && next_central;
    assign pair_replace=clear_native || reload_native;
    assign pair_replacement=clear_native ? 26'd0 : fhs_clk27_2;
    always @(posedge clk) begin
        slot_start <= 0;
        if (clear_native) begin
            recovering <= 0;
            locked <= 0;
            pending <= 0;
            second_half <= 0;
            native_clock <= 0;
            upcoming_clock <= 28'd2;
            sample_in_half <= 0;
            expected_tick <= 0;
        end else if (sample_valid) begin
            expected_tick <= sample_tick + 64'd1;
            if (fhs_start) begin
                recovering <= 0;
                locked <= timely && fhs_verified;
                pending <= timely && !fhs_verified;
                second_half <= past_half;
                sample_in_half <= past_half ? age[WIDTH-1:0]-HALF_SLOT_SAMPLES : age[WIDTH-1:0];
                native_clock <= {fhs_clk27_2,slot_phase,1'b0}+past_half;
                upcoming_clock <= {{fhs_clk27_2,slot_phase}+27'd1,1'b0};
            end else if (running) begin
                sample_in_half <= half_boundary ? 0 : sample_in_half + 1'b1;
                if (locked || recovering) begin
                    if(expire) begin locked<=0; recovering<=1; end
                    else if(restore) begin locked<=1; recovering<=0; end
                    if (half_boundary) begin
                        native_clock <= native_clock + 1'b1;
                        if(native_clock[0]) upcoming_clock <= upcoming_clock + 28'd2;
                        slot_start <= native_clock[0];
                    end
                end else if (half_boundary && second_half) begin
                    pending <= 0;
                end else if (fhs_verified) begin
                    native_clock <= {fhs_clk27_2, slot_phase, 1'b0} + (second_half || half_boundary);
                    upcoming_clock <= {{fhs_clk27_2,slot_phase}+27'd1,1'b0};
                    pending <= 0;
                    locked <= 1;
                end else if (half_boundary) begin
                    second_half <= 1;
                end
            end
        end
    end
endmodule

// Identify a small signed distance modulo 2^64 while retaining the low bits.
module br_clock_tick_delta #(parameter integer BITS=15) (
    input wire [63:0] later, earlier,
    output wire [BITS:0] delta,
    output wire forward_near, backward_near
);
    assign delta=later[BITS:0]-earlier[BITS:0];
    wire [63:BITS+1] changed=later[63:BITS+1]^earlier[63:BITS+1];
    // If a difference bit is zero, its outgoing borrow is (~later & earlier).
    // If it is one, the complement of its outgoing borrow is (later & ~earlier).
    // Checking every adjacent pair in parallel verifies the extension through bit 63.
    assign forward_near=!delta[BITS] && changed==((~later[62:BITS]) & earlier[62:BITS]);
    assign backward_near=delta[BITS] && changed==(later[62:BITS] & (~earlier[62:BITS]));
endmodule
`default_nettype wire
