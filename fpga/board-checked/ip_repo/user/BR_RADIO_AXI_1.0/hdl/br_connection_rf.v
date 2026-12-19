`timescale 1ns/1ps
`default_nettype none
module br_connection_rf #(
    parameter integer HALF_SLOT_SAMPLES = 15625,
    parameter integer GUARD_SAMPLES = 0,
    parameter integer MAX_UNOBSERVED_PAIRS = 64, RECOVERY_PAIRS = 0, WINDOW_RADIO = 0, HOP_WORKER_CDC = 0, CACHE_PREVIEW_BOUNDARY = 0, CACHE_PHASE_GEOMETRY=0, PHASE_WORKER_CDC=0, STAGE_HOP_REQUEST=0, LOCAL_AFH_VALIDATOR=0, AFH_PAIR_LOOKAHEAD=0, LOCK_INPUTS_SYNCED=0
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
    output wire afh_accepted,afh_rejected,afh_active,
    // Radio-domain grant and interval in which the previous packet no longer needs the LO.
    input wire rf_owned, retune_allowed,
    // Loader holds the completed profile stable until selected or the reservation expires.
    input wire profile_valid,
    input wire [27:0] profile_clock,
    input wire [6:0] profile_channel,
    input wire [2:0] profile_slot,
    input wire rx_lock_pin, tx_lock_pin,
    input wire [3:0] legacy_ctrl_in,
    output wire [3:0] ctrl_in,
    output wire recovery_rx_slot,
    output wire rf_locks_ok, rf_settled, reservation_tuned,
    output wire [27:0] tuned_tag,
    output wire locked, reservation_valid, rf_slot_valid, rf_slot_missed,
    output wire [27:0] reservation_clock,
    output wire [6:0] reservation_channel,
    output reg window_tune,
    output wire [6:0] window_target,
    input wire window_ready,
    input wire [6:0] window_channel,
    output wire next_window_tune,
    output wire [6:0] next_window_target,
    output wire candidate_valid,candidate_missed,candidate_recovery,candidate_preview
);
    wire owned = enable && rf_owned;
    wire preview_due,preview_match;
    wire prepared, slot_valid, slot_missed, slot_start, slot_match;
    wire [6:0] kernel_channel;
    wire selected_afh_mode;
    br_connection_slots #(.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),
        .MAX_UNOBSERVED_PAIRS(MAX_UNOBSERVED_PAIRS),.RECOVERY_PAIRS(RECOVERY_PAIRS),.HOP_WORKER_CDC(HOP_WORKER_CDC),.CACHE_PREVIEW_BOUNDARY(CACHE_PREVIEW_BOUNDARY),.CACHE_PHASE_GEOMETRY(CACHE_PHASE_GEOMETRY),.PHASE_WORKER_CDC(PHASE_WORKER_CDC),.STAGE_HOP_REQUEST(STAGE_HOP_REQUEST),.LOCAL_AFH_VALIDATOR(LOCAL_AFH_VALIDATOR),.AFH_PAIR_LOOKAHEAD(AFH_PAIR_LOOKAHEAD)) slots (
        .clk(clk), .rst_n(rst_n), .ctrl_clk(ctrl_clk), .ctrl_rstn(ctrl_rstn), .worker_rf_ready(worker_rf_ready), .enable(owned), .sample_valid(sample_valid),
        .sample_gap(sample_gap), .sample_tick(sample_tick), .anchor_tick(anchor_tick), .fhs_start(fhs_start),
        .fhs_verified(fhs_verified), .fhs_clk27_2(fhs_clk27_2), .slot_phase(slot_phase),
        .observe(observe),.observe_begin(observe_begin),.observed_tag(observed_tag),.observed_tick(observed_tick),
        .rx_preview(preview_due),.rx_edge_tick(rx_edge_tick),
        .recovering(recovering),.sync_recovered(sync_recovered),
        .sync_updated(sync_updated),.sync_expired(sync_expired),
        .afh_submit(afh_submit),.afh_mode(afh_mode),.afh_instant(afh_instant),.afh_map(afh_map),
        .afh_accepted(afh_accepted),.afh_rejected(afh_rejected),.afh_active(afh_active),.selected_afh_mode(selected_afh_mode),
        .fhs_lap(fhs_lap), .fhs_uap(fhs_uap), .locked(locked), .prepared(prepared),
        .slot_valid(slot_valid), .slot_missed(slot_missed),
        .slot_start(slot_start), .slot_match(slot_match), .preview_match(preview_match),
        .channel_clock(reservation_clock), .channel(kernel_channel)
    );
    wire locks_high;
    generate if (LOCK_INPUTS_SYNCED) begin : shared_locks
        assign locks_high = rx_lock_pin && tx_lock_pin;
    end else begin : local_locks
        (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] rx_sync, tx_sync;
        always @(posedge clk) begin
            if (!rst_n) begin rx_sync <= 0; tx_sync <= 0; end
            else begin
                rx_sync <= {rx_sync[0],rx_lock_pin};
                tx_sync <= {tx_sync[0],tx_lock_pin};
            end
        end
        assign locks_high = rx_sync[1] && tx_sync[1];
    end endgenerate
    assign rf_locks_ok=locks_high;
    reg selected;
    reg [2:0] selected_slot;
    reg [6:0] selected_channel;
    reg [27:0] selected_clock;
    assign ctrl_in = !WINDOW_RADIO && rst_n && owned && selected ? {selected_slot,1'b0} : legacy_ctrl_in;
    wire live = rst_n && owned && (locked || recovering) && !sample_gap;
    assign reservation_valid = live && prepared;
    reg have_central_channel;
    reg [25:0] central_pair;
    reg [6:0] central_channel;
    always @(posedge clk) begin
        if(!live || fhs_start) have_central_channel<=0;
        else if(slot_valid && !reservation_clock[1]) begin
            have_central_channel<=rf_slot_valid;
            central_pair<=reservation_clock[27:2];
            central_channel<=selected_channel;
        end
    end
    // During AFH recovery the frequency actually received may differ from the
    // new map's calculation for this pair. The single-slot reply uses that RX frequency.
    wire same_channel=selected_afh_mode && !fhs_start && reservation_clock[1] &&
        have_central_channel && central_pair==reservation_clock[27:2];
    wire [6:0] candidate_channel=same_channel ? central_channel : kernel_channel;
    assign reservation_channel=live ? candidate_channel : kernel_channel;
    wire matching_profile = reservation_valid && profile_valid &&
                            profile_clock == reservation_clock && profile_channel == candidate_channel;
    wire select_window = WINDOW_RADIO && reservation_valid && retune_allowed;
    wire select_new = !WINDOW_RADIO && matching_profile && retune_allowed && profile_slot != ctrl_in[3:1];
    wire reuse = !WINDOW_RADIO && matching_profile && selected && profile_slot == selected_slot &&
                 profile_channel == selected_channel;
    localparam integer COUNT_WIDTH = GUARD_SAMPLES > 0 ? $clog2(GUARD_SAMPLES+1) : 1;
    reg [COUNT_WIDTH-1:0] stable_samples;
    wire settled = GUARD_SAMPLES > 0 && stable_samples == GUARD_SAMPLES;
    wire channel_ready = WINDOW_RADIO ? window_ready && window_channel == selected_channel : settled;
    assign window_target = WINDOW_RADIO ? selected_channel : 7'd0;
    assign next_window_tune=live && select_window;
    assign next_window_target=!WINDOW_RADIO || !live ? 7'd0 : select_window ? candidate_channel : selected_channel;
    assign tuned_tag=selected_clock;
    wire selected_ready=selected && locks_high && channel_ready;
    wire tuned_match=selected && selected_clock==reservation_clock && selected_channel==candidate_channel;
    assign rf_settled=live && selected_ready;
    assign reservation_tuned=reservation_valid && tuned_match;
    assign candidate_preview=preview_match && tuned_match && selected_ready;
    assign rx_preview=preview_due && reservation_tuned && rf_settled;
    reg ready_before_edge;
    always @(posedge clk) begin
        if (!live) begin
            selected <= 0;
            selected_slot <= 0;
            selected_clock <= 0;
            selected_channel <= 0;
            stable_samples <= 0;
            ready_before_edge <= 0;
            window_tune <= 0;
        end else begin
            window_tune <= next_window_tune;
            ready_before_edge <= reservation_tuned && !select_new && rf_settled;
            if (select_window) begin
                selected <= 1;
                selected_clock <= reservation_clock;
                selected_channel <= candidate_channel;
            end else if (select_new) begin
                selected <= 1;
                selected_slot <= profile_slot;
                selected_clock <= profile_clock;
                selected_channel <= profile_channel;
            end else if (reuse && retune_allowed) selected_clock <= profile_clock;
            if (select_new || !selected || !locks_high) stable_samples <= 0;
            else if (sample_valid && !settled && GUARD_SAMPLES > 0) stable_samples <= stable_samples + 1'b1;
        end
    end
    wire edge_ready = locks_high && ready_before_edge && (!WINDOW_RADIO || channel_ready);
    wire slot_ready = live && slot_valid && edge_ready;
    wire candidate_ready = slot_start && slot_match && edge_ready;
    assign candidate_valid = candidate_ready && locked;
    assign candidate_recovery = candidate_ready && recovering && !reservation_clock[1];
    assign candidate_missed = slot_start && !candidate_ready;
    assign rf_slot_valid = slot_ready && locked;
    assign recovery_rx_slot = slot_ready && recovering && !reservation_clock[1];
    assign rf_slot_missed = live && (slot_missed || (slot_valid && !slot_ready));
endmodule
`default_nettype wire
