`timescale 1ns/1ps
`default_nettype none
module br_connection_slots #(
    parameter integer HALF_SLOT_SAMPLES = 15625,
    parameter integer MAX_UNOBSERVED_PAIRS = 64, RECOVERY_PAIRS = 0, HOP_WORKER_CDC = 0, CACHE_PREVIEW_BOUNDARY = 0, CACHE_PHASE_GEOMETRY=0, PHASE_WORKER_CDC=0, STAGE_HOP_REQUEST=0, LOCAL_AFH_VALIDATOR=0, AFH_PAIR_LOOKAHEAD=0
) (
    input wire clk, rst_n, ctrl_clk, ctrl_rstn, worker_rf_ready, enable, sample_valid, sample_gap,
    input wire [63:0] sample_tick, anchor_tick,
    input wire fhs_start, fhs_verified,
    input wire [25:0] fhs_clk27_2,
    input wire slot_phase,
    input wire [23:0] fhs_lap,
    input wire [7:0] fhs_uap,
    input wire observe, observe_begin,
    input wire [27:0] observed_tag,
    input wire [63:0] observed_tick,
    output wire recovering,sync_recovered,
    output wire rx_preview,
    output wire [63:0] rx_edge_tick,
    output wire sync_updated,sync_expired,
    input wire afh_submit,afh_mode,
    input wire [31:0] afh_instant,
    input wire [79:0] afh_map,
    output wire afh_accepted,afh_rejected,afh_active,selected_afh_mode,
    output wire locked, prepared, slot_valid, slot_missed,
    output wire [27:0] channel_clock,
    output wire [6:0] channel,
    output wire slot_start,slot_match,preview_match
);
    wire [27:0] native_clock,upcoming;
    wire pair_advance,pair_replace,preview_candidate;
    wire [25:0] pair_replacement;
    br_fhs_clock #(.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),
        .MAX_UNOBSERVED_PAIRS(MAX_UNOBSERVED_PAIRS),.RECOVERY_PAIRS(RECOVERY_PAIRS),.CACHE_PREVIEW_BOUNDARY(CACHE_PREVIEW_BOUNDARY),.CACHE_PHASE_GEOMETRY(CACHE_PHASE_GEOMETRY),.PHASE_WORKER_CDC(PHASE_WORKER_CDC)) clock_anchor (
        .clk(clk), .rst_n(rst_n), .enable(enable), .sample_valid(sample_valid),
        .sample_gap(sample_gap), .sample_tick(sample_tick), .anchor_tick(anchor_tick), .fhs_start(fhs_start),
        .fhs_verified(fhs_verified), .fhs_clk27_2(fhs_clk27_2), .slot_phase(slot_phase),
        .observe(observe),.observe_begin(observe_begin),.ctrl_clk(ctrl_clk),.ctrl_rstn(ctrl_rstn),.worker_rf_ready(worker_rf_ready),.observed_tag(observed_tag),.observed_tick(observed_tick),
        .rx_preview(rx_preview),.preview_candidate(preview_candidate),.rx_edge_tick(rx_edge_tick),
        .recovering(recovering),.sync_recovered(sync_recovered),
        .sync_updated(sync_updated),.sync_expired(sync_expired),
        .locked(locked), .slot_start(slot_start), .native_clock(native_clock), .upcoming_clock(upcoming),
        .pair_advance(pair_advance),.pair_replace(pair_replace),.pair_replacement(pair_replacement)
    );
    reg [27:0] address;
    always @(posedge clk) begin
        if (!rst_n || !enable || sample_gap) address <= 0;
        else if (sample_valid && fhs_verified && (fhs_start || (!locked && !recovering)))
            address <= {fhs_uap[3:0],fhs_lap};
    end
    wire live = rst_n && enable && (locked || recovering) && !sample_gap;
    wire busy, have_result, error;
    wire current_bank,upcoming_bank;
    reg kernel_bank,kernel_current;
    wire result_ok=have_result && !error && kernel_current;
    wire upcoming_match=result_ok && channel_clock==upcoming && kernel_bank==upcoming_bank;
    assign prepared=live && upcoming_match;
    assign preview_match=preview_candidate && upcoming_match;
    wire start_kernel=live && !busy && !prepared;
    always @(posedge clk) begin
        if(!live) kernel_current<=0;
        else if(start_kernel) begin kernel_current<=1;kernel_bank<=upcoming_bank;end
        else if(kernel_bank!=upcoming_bank) kernel_current<=0;
    end
    reg prepared_before_edge;
    always @(posedge clk) prepared_before_edge <= prepared;
    assign slot_match = prepared_before_edge && result_ok && kernel_bank==current_bank && channel_clock==native_clock;
    assign slot_valid = live && slot_start && slot_match;
    assign slot_missed = live && slot_start && !slot_valid;

    wire upcoming_mode;
    wire [79:0] upcoming_map;
    br_afh_schedule #(.LOCAL_VALIDATOR(LOCAL_AFH_VALIDATOR),.PAIR_LOOKAHEAD(AFH_PAIR_LOOKAHEAD)) afh(
        .pair_advance(pair_advance),.pair_replace(pair_replace),.pair_replacement(pair_replacement),.clk(clk),.live(live && !fhs_start),.native_clock(native_clock),.upcoming(upcoming),
        .afh_submit(afh_submit),.afh_mode(afh_mode),.afh_instant(afh_instant),.afh_map(afh_map),
        .afh_accepted(afh_accepted),.afh_rejected(afh_rejected),.afh_active(afh_active),.selected_mode(selected_afh_mode),
        .current_bank(current_bank),.upcoming_bank(upcoming_bank),.upcoming_mode(upcoming_mode),.upcoming_map(upcoming_map));
    generate if(HOP_WORKER_CDC) begin : clocked_kernel
        wire worker_ready,worker_busy,returned,returned_error;
        wire [27:0] returned_tag;
        wire [6:0] returned_channel;
        reg result_present,result_error;
        reg [27:0] result_clock;
        reg [6:0] result_channel;
        br_hop_worker_cdc #(.STAGE_REQUEST(STAGE_HOP_REQUEST)) hop(.rf_clk(clk),.ctrl_clk(ctrl_clk),.rf_rstn(worker_rf_ready),.ctrl_rstn(ctrl_rstn),
            .live(live),.cancel(fhs_start),.start(start_kernel),.adaptive(upcoming_mode),
            .bank(upcoming_bank),.address(address),.packet_clock(upcoming),.central_slots(3'd1),.channel_map(upcoming_map),
            .rf_ready(worker_ready),.busy(worker_busy),.result_valid(returned),.result_error(returned_error),.result_bank(),
            .result_tag(returned_tag),.channel(returned_channel));
        assign busy=worker_busy || returned || fhs_start;
        assign have_result=worker_ready && !fhs_start && result_present;
        assign {error,channel_clock,channel}={result_error,result_clock,result_channel};
        always @(posedge clk) begin
            if(!worker_ready) begin
                result_present<=0;result_error<=0;result_clock<=0;result_channel<=0;
            end else if(!live || fhs_start || start_kernel) result_present<=0;
            else if(returned) begin
                result_present<=1;result_error<=returned_error;
                result_clock<=returned_tag;result_channel<=returned_channel;
            end
        end
    end else begin : direct_kernel
        br_connection_channel kernel(.clk(clk),.live(live),.start(start_kernel),.adaptive(upcoming_mode),
            .address(address),.packet_clock(upcoming),.central_slots(3'd1),.channel_map(upcoming_map),
            .busy(busy),.result_valid(have_result),.result_error(error),.result_tag(channel_clock),.channel(channel));
    end endgenerate
endmodule
`default_nettype wire
