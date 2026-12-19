`timescale 1ns/1ps
`default_nettype none
module br_connection_radio #(
    parameter integer HALF_SLOT_SAMPLES=15625, GUARD_SAMPLES=0, TX_TAIL_SAMPLES=0,
    parameter integer MAX_UNOBSERVED_PAIRS=64, RECOVERY_PAIRS=4, EXTERNAL_AFH_CONTROL=0, AUTO_PAGE_SCAN=0,
    parameter integer USE_TIME_DISCONTINUITY=0, WINDOW_RADIO=0, HOP_WORKER_CDC=0, GRANT_LOOKAHEAD=0, RF_FHS_DEFER=0, TX_PAYLOAD_BANK=0, SPLIT_PAGE_PERMIT=0, CACHE_PREVIEW_BOUNDARY=0, CACHE_PHASE_GEOMETRY=0, PHASE_WORKER_CDC=0, EARLY_PAGE_TX_STOP=0, TX_FHS_DEFER=0, STAGE_HOP_REQUEST=0, TX_PHASE_COMMIT=0, EARLY_PAGE_RF_STOP=0, CACHE_DAC_EPOCH=0, SPLIT_NULL_DEADLINE=0, TRUST_TX_TIMEKEEPER_TICK=0, PREPARE_NULL_JOB=0, LOCAL_AFH_VALIDATOR=0, AFH_PAIR_LOOKAHEAD=0, RADIO_CADENCE=4, TX_PIPE_SAMPLES=2, RX_BANK=1, DM1_QUEUE=0, DM1_TX=0, DM1_TX_ARQ=0, DM1_RX_ARQ=0, MIXED_ACL=0,
    parameter integer CONFIGURABLE_SCAN=0, DUAL_SCAN=0, SEALED_DM1_TX=0, SEALED_DM1_RX=0, STOP_VERDICT=0, RESUME_RX=0, RESUME_TX=0,
    parameter [15:0] LOCAL_NAP=16'h0282,
    parameter integer DIRECT_TIME_FAULT=0
) (
    input wire radio_clk, radio_rstn, enable, rf_owned, sample_valid, sample_gap,
    input wire issued_valid,
    input wire [31:0] issued_id,mode_epoch,
    output reg [31:0] tx_packet_id,tx_packet_epoch,
    output wire tx_packet_live,tx_idle,
    input wire [63:0] sample_tick,
    input wire page_window, tick_source_ok, slot_phase, adc_valid_i, adc_valid_q,
    input wire [15:0] adc_i, adc_q,
    output wire sync_updated,sync_expired,recovering,sync_recovered,recovery_observation,
    output wire page_verified, poll_verified, rx_afh_verified, rx_afh_mode, rx_afh_seqn,
    output wire [18:0] page_diag,
    output wire [7:0] null_diag,
    output wire [255:0] track_stats,
    output wire [95:0] arq_stats,
    output wire [76:0] page_fields,
    output wire rx_dm1_verified,rx_dm1_seqn,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 rx_dm1_data_signal DATA" *)
    output wire [143:0] rx_dm1_data,
    output wire [31:0] rx_afh_instant,
    output wire [79:0] rx_afh_map,
    output wire [63:0] poll_tick,
    output wire [27:0] poll_slot_tag,
    output wire [6:0] poll_channel,
    output reg [63:0] packet_tick,
    input wire [4:0] page_phase,
    input wire [7:0] local_uap,
    input wire [63:0] local_dac,
    input wire page_rf_ready, dac_enable_i, dac_enable_q, dac_valid_i, dac_valid_q,
    input wire [15:0] legacy_i, legacy_q,
    output wire [15:0] dac_i, dac_q,
    output wire tx_drained,tx1_mute,tx_word_valid,tx_path_busy,tx_rf_ready,
    output wire [63:0] drained_tick,
    output wire id_valid, id_bit, id_last,
    output wire signed [15:0] id_i, id_q,
    output wire [63:0] id_start_tick,
    output wire [47:0] central_address,
    output wire [2:0] lt_addr,
    output wire [63:0] sync_word,
    input wire afh_submit,afh_mode,
    input wire [31:0] afh_instant,
    input wire [79:0] afh_map,
    output wire afh_accepted,afh_rejected,afh_active,
    input wire retune_allowed, rx_lock_pin, tx_lock_pin,
    input wire [3:0] legacy_ctrl_in,
    output wire [3:0] ctrl_in,
    output wire locked, rf_slot_valid, rf_slot_missed,
    input wire worker_rf_ready, worker_ctrl_ready,
    input wire axi_clk, axi_rstn, br_mode, loader_abort, br_ready, br_done,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 fastlock_done_tag DATA" *)
    input wire [27:0] done_clock,
    input wire [6:0] done_channel,
    input wire [2:0] done_slot,
    output wire br_valid, br_ack,
    output wire [27:0] br_slot_tag,
    output wire [6:0] br_channel,
    output wire [2:0] br_slot, br_active_slot,
    input wire air_live,air_enable,air_tx_valid,air_tx_dh,
    input wire [31:0] air_resume_ticket,
    input wire [255:0] air_tx_data,
    input wire [4:0] air_meta,
    output wire air_tx_ready,air_attempt,air_ack,
    output wire [15:0] air_diag,
    output wire air_idle,air_stop,output wire [1:0] air_seq,
    output wire packet_encrypted,control_only,input wire air_fault,
    input wire tx_dm1_seqn,
    // {sealed DM1, expected TX SEQN, expected LT_ADDR}, radio clock domain.
    input wire tx_resume,
    input wire [4:0] tx_sealed_meta,
    output wire tx_sealed_abort,tx_sealed_capable,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 tx_dm1_valid_signal DATA" *)
    input wire tx_dm1_valid,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 tx_dm1_data_signal DATA" *)
    input wire [143:0] tx_dm1_data,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 acl_tx_ext_signal DATA" *)
    input wire [80:0] acl_tx_ext,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 acl_rx_ext_signal DATA" *)
    output wire [80:0] acl_rx_ext,
    output wire tx_dm1_selected,
    output wire peer_header_valid,peer_arqn,peer_flow,
    output wire [3:0] peer_type,
    input wire dm1_take,
    output wire dm1_live,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 dm1_valid_signal DATA" *)
    output wire dm1_valid,
    output wire dm1_seqn,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 dm1_data_signal DATA" *)
    output wire [143:0] dm1_data,
    output wire [2:0] dm1_level,
    input wire time_discontinuous, window_profiles_ready,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 page_scan_activity_signal DATA" *)
    input wire [31:0] page_scan_activity,
    output wire tx_dm1_ready,tx_dm1_rejected,tx_dm1_occupied,tx_dm1_retry,tx_dm1_acked,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 page_cod_signal DATA" *)
    output wire [23:0] page_cod,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 scan_mode_signal DATA" *)
    input wire [1:0] scan_mode,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 inquiry_seed_signal DATA" *)
    input wire [15:0] inquiry_seed,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 inquiry_scan_activity_signal DATA" *)
    input wire [31:0] inquiry_scan_activity,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 local_cod_signal DATA" *)
    input wire [23:0] local_cod,
    output wire [31:0] id1_diag,
    output wire [31:0] slot_diag,
    output wire [15:0] poll_diag,
    output wire history_active,
    output wire [31:0] history_diag,
    output wire [4:0] sequence_state,
    // Radio-domain epoch must be stable from the first sealed TX admission to link teardown.
    input wire [31:0] rx_sealed_epoch,rx_verdict_ticket,
    input wire rx_sealed_ready,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 rx_verdict_valid_signal DATA" *)
    input wire rx_verdict_valid,
    input wire rx_mic_ok,
    input wire [1:0] rx_stop_auth,
    output wire rx_resume_offer,
    output wire rx_sealed_offer,rx_sealed_seqn,rx_sealed_commit,rx_sealed_retire,rx_sealed_abort,rx_sealed_failed,
    output wire [31:0] rx_sealed_ticket,
    (* X_INTERFACE_INFO = "xilinx.com:signal:data:1.0 rx_sealed_data_signal DATA" *)
    output wire [256:0] rx_sealed_data,
    output wire rx_sealed_capable,resume_capable
);
    localparam integer AUTO_WINDOW=WINDOW_RADIO && AUTO_PAGE_SCAN;
    localparam integer REPLY_STAGE_AHEAD=1+TX_PIPE_SAMPLES+(WINDOW_RADIO ? (RADIO_CADENCE==2 ? 4 : 2) : 0);
    wire connection_allowed, connection_phase, slot_ok, slot_missed;
    reg have_sample;
    reg [63:0] next_sample_tick;
    wire time_gap=USE_TIME_DISCONTINUITY ? time_discontinuous : (sample_tick!=next_sample_tick);
    wire tick_jump=have_sample && sample_valid && time_gap;
    wire timing_gap=sample_gap || ((DIRECT_TIME_FAULT && USE_TIME_DISCONTINUITY) ? time_discontinuous : tick_jump);
    wire calibrated=!WINDOW_RADIO || window_profiles_ready;
    wire active=enable && rf_owned && calibrated && tick_source_ok && !timing_gap;
    always @(posedge radio_clk) begin
        if(!radio_rstn || !active) have_sample<=0;
        else if(sample_valid) begin have_sample<=1; next_sample_tick<=sample_tick+1'b1; end
    end
    wire context_valid=locked || recovering;
    wire decoded, candidate, poll_decoded, rf_locks_ok;
    wire reservation_valid, profile_cached;
    wire [27:0] reservation_clock, profile_clock;
    wire [6:0] reservation_channel, profile_channel;
    wire [2:0] profile_slot;
    localparam integer SHARED_SCAN=DUAL_SCAN && AUTO_WINDOW && CONFIGURABLE_SCAN && RADIO_CADENCE==2;
    wire scan_running=AUTO_PAGE_SCAN && active && retune_allowed && !recovering && !connection_phase;
    wire scan_active;
    assign scan_active=scan_running && (!SHARED_SCAN || scan_mode[1]);
    wire page_due,page_hold,page_grant,page_tune,page_preview;
    wire [6:0] page_target,page_preview_target;
    wire inquiry_grant,inquiry_listen,inquiry_id_seen,inquiry_rx_window;
    // The decoder sees both ID types as scan traffic, even on a same-channel handoff.
    reg prior_inquiry;
    always @(posedge radio_clk) prior_inquiry<=radio_rstn && inquiry_grant;
    wire page_rx_owner;
    assign page_rx_owner=page_grant && (!SHARED_SCAN || !prior_inquiry);
    wire [63:0] inquiry_id_tick,inquiry_access;
    wire [4:0] inquiry_id_x,inquiry_x,inquiry_offset;
    wire [6:0] inquiry_id_channel,inquiry_channel;
    wire scan_window,first_request,first_done,reply_active,first_rf_ready,scan_reservation,page_id_seen;
    wire [1:0] first_failure;
    wire raw_drain;
    wire [63:0] first_anchor,page_id_tick,rx_tick,rx_candidate_tick;
    wire fhs_window,fhs_anchor_ok,second_active,second_ready,second_abort;
    wire [4:0] response_phase;
    wire receive_window=AUTO_PAGE_SCAN ? fhs_window && !(candidate && !fhs_anchor_ok) :
        active && page_window && !connection_phase && !recovering;
    wire [3:0] scan_ctrl,window_ctrl;
    wire scan_tune,connection_tune,window_ready,scan_window_ready,connection_window_ready;
    wire [6:0] scan_target,connection_target,window_channel,next_scan_target,next_connection_target;
    wire next_scan_tune,next_connection_tune;
    wire iq_strobe,iq_i_valid,iq_q_valid,iq_time_ok,iq_adjacent;
    wire [63:0] iq_tick;
    wire [15:0] iq_i,iq_q;
    wire [63:0] diag_dac_tick;
    wire page_permit,page_strobe,page_mute,response_owned;
    wire page_word,page_busy,inquiry_word,inquiry_busy,inquiry_tracking;
    wire inquiry_start=SHARED_SCAN && inquiry_id_seen && inquiry_listen && !response_owned;
    wire inquiry_cancel=response_owned && !tx_packet_live;
    assign tx_word_valid=response_owned ? inquiry_word : page_word;
    assign tx_path_busy=page_busy || inquiry_busy;
    wire [15:0] page_bb_i,page_bb_q,page_dac_i,page_dac_q;
    wire bb_tx_permit,bb_tx_strobe,converted_valid;
    wire [63:0] bb_tx_tick,converted_tick;
    wire [15:0] bb_tx_i,bb_tx_q,converted_i,converted_q;
    wire [27:0] scan_tag;
    wire [6:0] scan_channel;
    wire scan_epoch_ok,scan_slot_edge;
    wire [27:0] scan_native_clock;
    br_page_scan #(.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),.GUARD_SAMPLES(GUARD_SAMPLES),
        .TX_TAIL_SAMPLES(TX_TAIL_SAMPLES),.WINDOW_RADIO(WINDOW_RADIO),.CONTIGUOUS_SAMPLE_TICKS(AUTO_WINDOW),
        .PIPELINE_BODY_WINDOW(AUTO_WINDOW && USE_TIME_DISCONTINUITY),.WINDOW_TX_LEAD(REPLY_STAGE_AHEAD),
        .CLOCKS_PER_SAMPLE(RADIO_CADENCE),.CONFIGURABLE_SCAN(CONFIGURABLE_SCAN)) scan (
        .native_clock(scan_native_clock),.slot_edge(scan_slot_edge),
        .scan_interval_slots(page_scan_activity[15:0]),.scan_window_slots(page_scan_activity[31:16]),
        .clk(radio_clk),.rst_n(radio_rstn),.active(scan_active),.sample_valid(sample_valid),.sample_tick(sample_tick),
        .body_time_discontinuous(time_discontinuous),
        .locks_ok(rf_locks_ok),.local_address({local_uap[3:0],local_dac[57:34]}),.id_seen(page_id_seen),.id_tick(page_id_tick),
        .first_failure(first_failure),.first_id_done(first_done),.body_start(candidate),.body_tick(rx_candidate_tick),.fhs_tick(packet_tick),.fhs_verified(page_verified),
        .fhs_window(fhs_window),.fhs_anchor_ok(fhs_anchor_ok),.response_phase(response_phase),
        .second_active(second_active),.second_ready(second_ready),.second_abort(second_abort),.parked_ctrl(legacy_ctrl_in),.profile_valid(profile_cached),.profile_tag(profile_clock),
        .profile_channel(profile_channel),.profile_slot(profile_slot),.reservation_valid(scan_reservation),
        .reservation_tag(scan_tag),.reservation_channel(scan_channel),.scan_window(scan_window),.scan_epoch_ok(scan_epoch_ok),.first_request(first_request),
        .reply_active(reply_active),.reply_ready(first_rf_ready),.ctrl_in(scan_ctrl),.anchor(first_anchor),
        .page_due(page_due),.page_hold(page_hold),.window_tune(page_tune),.window_target(page_target),
        .window_ready(scan_window_ready && page_grant),.window_channel(window_channel),
        .next_window_tune(page_preview),.next_window_target(page_preview_target));
    reg [47:0] master_addr;
    reg [23:0] master_cod;
    reg [63:0] master_sync;
    reg [2:0] master_lt;
    reg listening;
    wire [63:0] slot_tick;
    localparam integer SLOT_SAMPLES=2*HALF_SLOT_SAMPLES;
    localparam integer FIRST_POLL_SAMPLES=32*SLOT_SAMPLES;
    localparam integer DEADLINE_WIDTH=$clog2(FIRST_POLL_SAMPLES+1);
    reg awaiting_first_poll,first_poll_expired;
    reg [DEADLINE_WIDTH-1:0] first_poll_deadline;
    wire qualified_slot_ok,qualified_slot_missed,qualified_recovery;
    wire candidate_valid,candidate_missed,candidate_recovery;
    // In AUTO_WINDOW, connection_allowed implies rf.live and excludes both page aborts.
    assign slot_ok=AUTO_WINDOW ? candidate_valid : qualified_slot_ok;
    assign slot_missed=AUTO_WINDOW ? candidate_missed : qualified_slot_missed;
    wire recovery_rx_slot=AUTO_WINDOW ? candidate_recovery : qualified_recovery;
    wire dm1_header,dm1_decoded,afh_decoded;
    wire found_dh1_header,found_dh1,dh1_seqn,dh1_header,dh1_decoded;
    wire [225:0] plain_dh1_candidate;
    wire [223:0] dh1_data;
    localparam integer SEALED_ENABLED=SEALED_DM1_TX==1 && MIXED_ACL && DM1_TX_ARQ && DM1_TX && WINDOW_RADIO;
    localparam integer SEALED_RX_ENABLED=SEALED_DM1_RX==1 && SEALED_ENABLED && DM1_RX_ARQ && DM1_QUEUE && !EXTERNAL_AFH_CONTROL;
    localparam integer STOP_ENABLED=SEALED_RX_ENABLED && STOP_VERDICT==1;
    localparam integer RESUME_ENABLED=STOP_ENABLED && RESUME_RX==1;
    localparam integer RESUME_TX_ENABLED=RESUME_ENABLED && RESUME_TX==1;
    wire stop_hold,stop_commit,resume_crc,resume_received,resume_wait;
    reg encrypted_owner;
    reg locked_session;
    wire arq_ready,arq_ack,air_locked,air_selected,submit_valid;
    wire [4:0] selected_meta;
    wire resume_ack=resume_wait && arq_ack;
    wire resume_marker;
    assign resume_marker=RESUME_TX_ENABLED && air_selected && air_tx_valid && |air_resume_ticket;
    wire sealed_active,sealed_header,sealed_crc,sealed_seqn,sealed_arqn,sealed_flow;
    wire [255:0] sealed_data;
    wire sealed_dh1,sealed_dh1_header;
    wire scan_result_ok,page_result_ok,link_result_ok;
    wire sealed_head=sealed_header && link_result_ok && !rx_sealed_failed;
    wire sealed_body=sealed_crc && link_result_ok && !rx_sealed_failed;
    wire acl_header=dm1_header || dh1_header || sealed_head;
    wire resume_body;
    assign resume_body=RESUME_ENABLED && stop_hold && resume_crc && link_result_ok && !rx_sealed_failed;
    wire acl_decoded=dm1_decoded || dh1_decoded || sealed_body || resume_body;
    wire found_id,found_body,found_poll,found_header,found_dm1,scan_quarter;
    wire null_decoded,found_null,header_arqn,header_flow,header_seqn;
    wire rx_duplicate,rx_retained;
    reg receiving_dm1;
    wire [63:0] rx_sync;
    wire packet_in_window,recovery_packet_in_window,listen_time;
    wire raw_packet_in_window,raw_recovery_packet_in_window;
    br_connection_rx_windows #(.SLOT_SAMPLES(SLOT_SAMPLES)) rx_windows (
        .sealed_mode(sealed_active),.packet_tick(rx_tick),.sample_tick(sample_tick),.slot_tick(slot_tick),
        .recovering(recovering),.receiving_dm1(receiving_dm1),
        .normal_start(raw_packet_in_window),.recovery_start(raw_recovery_packet_in_window),.listen_time(listen_time));
    wire qualified_preview,candidate_preview;
    wire rx_preview=AUTO_WINDOW ? candidate_preview : qualified_preview;
    wire [63:0] rx_edge_tick;
    reg slot_confirmed;
    wire rx_healthy=radio_rstn && active && context_valid && connection_allowed && rf_locks_ok;
    wire listen_enabled=listening && rx_healthy && !rf_slot_missed;
    wire poll_window=listen_enabled && listen_time;
    wire launch_window=connection_allowed && (recovery_rx_slot || (rf_slot_valid && !reservation_clock[1]));
    wire early_open=rx_preview && rx_healthy && !reservation_clock[1];
    wire replace_slot=rx_healthy && !rf_slot_missed && (launch_window || early_open);
    wire [63:0] launch_tick=next_sample_tick-64'd1;
    generate if(AUTO_WINDOW) begin : slot_context_bank
        br_rx_slot_context context_bank(.clk(radio_clk),.rst_n(radio_rstn),.commit(replace_slot),
            .use_launch(launch_window),.launched(launch_tick),.previewed(rx_edge_tick),
            .meta({reservation_clock,reservation_channel}),.active_tick(slot_tick),.active_meta({poll_slot_tag,poll_channel}));
    end else begin : direct_slot_context
        reg [63:0] tick_q;
        reg [34:0] meta_q;
        always @(posedge radio_clk) if(replace_slot) begin
            tick_q<=launch_window ? launch_tick : rx_edge_tick;
            meta_q<={reservation_clock,reservation_channel};
        end
        assign slot_tick=tick_q;
        assign {poll_slot_tag,poll_channel}=meta_q;
    end endgenerate

    generate if(AUTO_WINDOW) begin : packet_window_cache
        br_rx_packet_window_cache qualify(.clk(radio_clk),.rst_n(radio_rstn),.replace_slot(replace_slot),
            .new_body(found_body),.raw_normal(raw_packet_in_window),.raw_recovery(raw_recovery_packet_in_window),
            .normal_start(packet_in_window),.recovery_start(recovery_packet_in_window));
    end else begin : direct_packet_window
        assign packet_in_window=raw_packet_in_window;
        assign recovery_packet_in_window=raw_recovery_packet_in_window;
    end endgenerate

    always @(posedge radio_clk) begin
        if(!poll_window || launch_window || early_open || acl_decoded || rx_duplicate) receiving_dm1<=0;
        else if(acl_header && !awaiting_first_poll && locked && slot_confirmed && packet_in_window) receiving_dm1<=1;
    end
    always @(posedge radio_clk) begin
        if(!rx_healthy || rf_slot_missed) begin
            listening<=0; slot_confirmed<=0;
        end else if(replace_slot) begin
            listening<=1;
            slot_confirmed<=launch_window;
        end else if(!poll_window || poll_decoded || null_decoded || acl_decoded || rx_duplicate) begin
            listening<=0; slot_confirmed<=0;
        end
    end
    wire [47:0] rx_address;
    wire [23:0] rx_cod;
    wire [25:0] rx_clock;
    wire [2:0] rx_lt;
    wire [2:0] requested_rx_mode={scan_window,listen_enabled,receive_window};
    wire [4:0] requested_page_phase=AUTO_PAGE_SCAN ? response_phase : page_phase;
    wire [2:0] decoder_mode;
    wire [4:0] decoder_phase;
    wire [27:0] decoder_slot_clock;
    wire iq_below_level;
    wire [2:0] header_diag;
    localparam integer THREE_RX=RX_BANK && AUTO_WINDOW && HALF_SLOT_SAMPLES==9600 && RADIO_CADENCE==2;
    wire center_id;
    wire [63:0] center_tick;
    wire [1:0] side_id;
    wire [127:0] side_tick;
    wire [1:0] selected_rx;
    wire [5:0] scan_diag;
    generate if(SHARED_SCAN) begin : dual_scan
        wire seeded=|inquiry_seed;
        wire inquiry_run,inquiry_tune,iq_next_tune,response_tune;
        wire [6:0] iq_next_channel,response_channel;
        wire ready,receipt,done,aborted,valid,last,flush,pipe_fault,tx_permit;
        wire [63:0] receipt_tick,start_tick;
        wire previous_bit,current_bit,following_bit,feed_valid,feed_last;
        wire [$clog2(2*HALF_SLOT_SAMPLES+625)-1:0] symbol_phase;
        wire [15:0] mod_i,mod_q,feed_i,feed_q,reply_i,reply_q;
        wire [1:0] repetition=page_scan_activity[15:0]<=16'd2048 ? 2'd1 : 2'd2;
        wire settled=inquiry_grant && scan_window_ready;
        wire permit=settled && response_tune && window_channel==response_channel;
        wire inputs_ok=adc_valid_i==sample_valid && adc_valid_q==sample_valid;
        br_scan_arbiter arbiter(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(scan_running),.link(connection_phase),.slot_edge(scan_slot_edge),
            .page_enable(scan_mode[1]),.inquiry_enable(scan_mode[0] && seeded),
            .page_interval(page_scan_activity[15:0]),.page_width(page_scan_activity[31:16]),
            .inquiry_interval(inquiry_scan_activity[15:0]),.inquiry_width(inquiry_scan_activity[31:16]),
            .page_due(page_due),.page_hold(page_hold),.page_tune(page_preview),.page_channel(page_preview_target),
            .inquiry_tune(inquiry_tune),.inquiry_hold(response_owned || (inquiry_id_seen && inquiry_listen)),
            .iq_next_tune(iq_next_tune),.iq_next_channel(iq_next_channel),.page_grant(page_grant),
            .inquiry_grant(inquiry_grant),.inquiry_run(inquiry_run),.next_tune(next_scan_tune),
            .next_channel(next_scan_target),.window_tune(scan_tune),.window_channel(scan_target));
        br_inquiry_window window(
            .clk(radio_clk),.rst_n(radio_rstn && seeded),.enable(inquiry_run),.slot_edge(scan_slot_edge),
            .native_clock(scan_native_clock),.interval_slots(inquiry_scan_activity[15:0]),
            .window_slots(inquiry_scan_activity[31:16]),.seed_valid(seeded),.seed(inquiry_seed),.reserved(1'b0),
            .response_owned(response_owned),.fhs_done(done),.rf_ready(settled),
            .active_channel(window_channel),.config_error(),.window_due(),.tune(inquiry_tune),
            .listen(inquiry_listen),.offset(inquiry_offset),.scan_x(inquiry_x),.scan_channel(inquiry_channel),.rand_slots());
        br_inquiry_id #(.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES)) detector(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(inquiry_listen && prior_inquiry && inputs_ok),.locked(rf_locks_ok),
            .tick_source_ok(iq_time_ok),.sample_valid(iq_strobe),.adc_valid_i(iq_i_valid),.adc_valid_q(iq_q_valid),
            .sample_below_level(iq_below_level),.sample_tick_adjacent(iq_adjacent),.active_channel(window_channel),
            .scan_channel(inquiry_channel),.scan_x(inquiry_x),.candidate(center_id),.candidate_tick(center_tick),
            .scan_window(inquiry_rx_window),.scan_word(inquiry_access),.id_seen(inquiry_id_seen),
            .id_tick(inquiry_id_tick),.id_channel(inquiry_id_channel),.id_x(inquiry_id_x));
        br_inquiry_response #(.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES),.STAGE_AHEAD(REPLY_STAGE_AHEAD)) response(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(inquiry_run),.cancel(inquiry_cancel || pipe_fault || !inputs_ok),
            .sample_gap(timing_gap),.adc_valid(sample_valid),.adc_tick(sample_tick),
            .native_clock(scan_native_clock),.listen(inquiry_listen),.offset(inquiry_offset),
            .scan_x(inquiry_x),.scan_channel(inquiry_channel),.id_seen(inquiry_id_seen),
            .id_tick(inquiry_id_tick),.id_x(inquiry_id_x),.id_channel(inquiry_id_channel),
            .local_dac(local_dac),.local_cod(local_cod),.local_nap_uap({LOCAL_NAP,local_uap}),.sr(repetition),
            .dac_valid(dac_valid_i),.dac_tick(diag_dac_tick),.active_channel(window_channel),.rf_ready(settled),
            .tx_ready(ready),.tx_drained(receipt),.drained_tick(receipt_tick),
            .response_owned(response_owned),.response_tune(response_tune),.response_channel(response_channel),
            .response_x(),.id_clkn(),.start_tick(start_tick),.valid(valid),.last(last),
            .previous_bit(previous_bit),.current_bit(current_bit),.following_bit(following_bit),
            .symbol_phase(symbol_phase),.flush(flush),.done(done),.aborted(aborted));
        br_gfsk_iq #(.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES),.STAGE_STEP(1),.TABLE_QUANTIZER(1),.COMPACT_STEP(1)) gfsk(
            .clk(radio_clk),.reset_phase(!response_owned),.valid(valid),.previous_bit(previous_bit),
            .current_bit(current_bit),.following_bit(following_bit),.symbol_phase(symbol_phase),.i_out(mod_i),.q_out(mod_q));
        br_inquiry_tuner route(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(inquiry_run),.tune(inquiry_tune),.scan_channel(inquiry_channel),
            .response_tune(response_tune),.response_channel(response_channel),.next_tune(iq_next_tune),
            .next_channel(iq_next_channel),.window_tune(),.window_channel(),.ready(ready),.tx_permit(tx_permit),
            .dac_valid(dac_valid_i),.dac_tick(diag_dac_tick),.valid(valid),.last(last),.converted_valid(converted_valid),
            .converted_tick(converted_tick),.converted_i(converted_i),.converted_q(converted_q),
            .feed_valid(feed_valid),.feed_i(feed_i),.feed_q(feed_q),.feed_last(feed_last),.pipe_fault(pipe_fault));
        br_tx1_output #(.TAIL_SAMPLES(TX_TAIL_SAMPLES>0 ? TX_TAIL_SAMPLES+TX_PIPE_SAMPLES : 0),
            .RADIO_CADENCE(RADIO_CADENCE),.RECEIPT_BANK(1)) sink(
            .clk(radio_clk),.rst_n(radio_rstn),.owned(enable && rf_owned),.page_rf_ready(permit),
            .cancel(inquiry_cancel || flush || pipe_fault),.sample_valid(dac_valid_i),.sample_tick(diag_dac_tick),
            .dac_enable_i(dac_enable_i),.dac_enable_q(dac_enable_q),.dac_valid_i(dac_valid_i),.dac_valid_q(dac_valid_q),
            .id_i(feed_i),.id_q(feed_q),.id_valid(feed_valid),.id_last(feed_last),.id_start_tick(start_tick),
            .word_valid(inquiry_word),.path_busy(inquiry_busy),.tracking(inquiry_tracking),.ready(ready),.dac_i(reply_i),.dac_q(reply_q),.drained(receipt),.drained_tick(receipt_tick),
            .legacy_i(16'd0),.legacy_q(16'd0),.live_tick_selected(1'b0),.live_tick(64'd0),.held_tick(64'd0),
            .transport_ready(),.transport_drained());
        assign {bb_tx_permit,bb_tx_strobe,bb_tx_i,bb_tx_q}=response_owned ?
            {tx_permit,valid,mod_i,mod_q} : {page_permit,page_strobe,page_bb_i,page_bb_q};
        assign {tx1_mute,dac_i,dac_q}=response_owned ? {~ready,reply_i,reply_q} : {page_mute,page_dac_i,page_dac_q};
    end else begin : page_only
        assign {inquiry_word,inquiry_busy,inquiry_tracking}=3'b000;
        assign response_owned=1'b0;
        assign {bb_tx_permit,bb_tx_strobe,bb_tx_i,bb_tx_q}={page_permit,page_strobe,page_bb_i,page_bb_q};
        assign {tx1_mute,dac_i,dac_q}={page_mute,page_dac_i,page_dac_q};
        assign page_grant=1'b1;
        assign {scan_tune,scan_target,next_scan_tune,next_scan_target}={page_tune,page_target,page_preview,page_preview_target};
        assign {inquiry_grant,inquiry_listen,inquiry_id_seen,inquiry_rx_window}=4'd0;
        assign {inquiry_id_tick,inquiry_access,inquiry_id_x,inquiry_x,inquiry_offset,inquiry_id_channel,inquiry_channel}=157'd0;
    end endgenerate
    generate if(THREE_RX) begin : id_select
        reg [1:0] chosen;
        reg claimed;
        wire [1:0] winner=center_id ? 2'd0 : side_id[0] ? 2'd1 : 2'd2;
        assign found_id=!claimed && (center_id || |side_id);
        assign page_id_tick=center_id ? center_tick : side_id[0] ? side_tick[63:0] : side_tick[127:64];
        assign selected_rx=inquiry_grant ? 2'd0 : chosen;
        always @(posedge radio_clk) begin
            if(!radio_rstn || !active) begin chosen<=0;claimed<=0;end
            else if(page_id_seen) begin chosen<=winner;claimed<=1;end
            else begin
                if(!decoder_mode[2]) claimed<=0;
                if(scan_window) chosen<=0;
            end
        end
    end else begin : single_rx
        assign found_id=center_id;
        assign page_id_tick=center_tick;
        assign selected_rx=0;
    end endgenerate
    assign page_id_seen=found_id && scan_result_ok;
    assign candidate=found_body && page_result_ok;
    assign null_decoded=found_null && link_result_ok;
    assign poll_decoded=found_poll && link_result_ok;
    assign dh1_header=MIXED_ACL && found_dh1_header && link_result_ok;
    assign dh1_decoded=MIXED_ACL && found_dh1 && link_result_ok;
    assign dm1_header=found_header && link_result_ok;
    assign dm1_decoded=found_dm1 && link_result_ok;
    br_page_iq_rx #(.RESUME_RX(RESUME_ENABLED),.SEALED_DM1_RX(SEALED_RX_ENABLED),.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES),.EXTERNAL_LEVEL(WINDOW_RADIO),.EXTERNAL_TICK_CHECK(WINDOW_RADIO),.PIPELINE_FHS_ABORT(WINDOW_RADIO)) receiver (
        .resume_mode(stop_hold),.resume_ack(resume_ack),.resume_crc_ok(resume_crc),
        .sealed_dh1(sealed_dh1),.sealed_dh1_header(sealed_dh1_header),
        .sealed_mode(sealed_active),.sealed_header(sealed_header),.sealed_crc_ok(sealed_crc),
        .sealed_seqn(sealed_seqn),.sealed_data(sealed_data),.sealed_arqn(sealed_arqn),.sealed_flow(sealed_flow),
        .sample_below_level(iq_below_level),.sample_tick_adjacent(iq_adjacent),
        .clk(radio_clk),.rst_n(radio_rstn),.page_window(decoder_mode[0]),.scan_window((page_rx_owner && decoder_mode[2]) || inquiry_rx_window),
        .page_id_seen(center_id),.page_id_tick(center_tick),.scan_quarter(scan_quarter),.tick_source_ok(iq_time_ok),
        .sample_valid(iq_strobe),.sample_tick(iq_tick),.adc_valid_i(iq_i_valid),.adc_valid_q(iq_q_valid),
        .adc_i(iq_i),.adc_q(iq_q),.local_dac(inquiry_grant ? inquiry_access : local_dac),.page_phase(decoder_phase),.local_uap(local_uap),
        .poll_window(decoder_mode[1]),.connection_sync(master_sync),.slot_clock(decoder_slot_clock),
        .connection_lt(master_lt),.central_uap(master_addr[31:24]),.poll_verified(found_poll),.header_diag(header_diag),
        .null_verified(found_null),.header_arqn(header_arqn),.header_flow(header_flow),.header_seqn(header_seqn),
        .plain_dh1_candidate(plain_dh1_candidate),.dh1_header(found_dh1_header),.dh1_verified(found_dh1),.dh1_data(dh1_data),.dh1_seqn(dh1_seqn),
        .dm1_header(found_header),.dm1_verified(found_dm1),.dm1_data(rx_dm1_data),.dm1_seqn(rx_dm1_seqn),.afh_verified(afh_decoded),.afh_mode(rx_afh_mode),.afh_seqn(rx_afh_seqn),
        .afh_instant(rx_afh_instant),.afh_map(rx_afh_map),.body_start(found_body),.candidate_tick(rx_candidate_tick),.packet_tick(rx_tick),.verified(decoded),.central_address(rx_address),
        .central_cod(rx_cod),.clk27_2(rx_clock),.lt_addr(rx_lt),.sync_word(rx_sync));
    assign poll_tick=rx_tick;
    wire valid_header=poll_decoded && poll_window && slot_confirmed;
    assign recovery_observation=valid_header && !awaiting_first_poll && recovering && recovery_packet_in_window;
    assign poll_verified=valid_header && locked && packet_in_window;
    wire acl_window=receiving_dm1 && locked && poll_window && slot_confirmed && packet_in_window;
    wire valid_dm1=dm1_decoded && acl_window;
    wire valid_dh1=dh1_decoded && acl_window;
    wire valid_sealed=sealed_body && acl_window && !replace_slot;
    assign rx_dm1_verified=valid_dm1;
    assign rx_afh_verified=valid_dm1 && afh_decoded && !air_locked;
    wire page_candidate=candidate && receive_window;
    reg pending,anchor_phase;
    reg [25:0] fhs_clk27_2;
    assign page_fields={fhs_clk27_2,master_lt,master_addr};
    assign page_cod=radio_rstn && active && (page_verified || context_valid) ? master_cod : 24'd0;
    assign central_address=context_valid ? master_addr : 0;
    assign lt_addr=context_valid ? master_lt : 0;
    assign sync_word=context_valid ? master_sync : 0;
    // Hold a single verified context across the next ADC strobe. Silence
    // after the packet may reset the demodulator, so retain every field.
    wire [63:0] next_strobe_tick=sample_valid ? sample_tick+64'd1 : next_sample_tick;
    wire next_strobe_timely=next_strobe_tick-rx_tick<SLOT_SAMPLES-4;
    assign page_verified=pending && receive_window && page_result_ok && sample_valid && !page_candidate;
    always @(posedge radio_clk) begin
        if (!radio_rstn || !receive_window || !page_result_ok || page_candidate) pending<=0;
        else if(decoded) begin
            pending<=have_sample && next_strobe_timely;
            packet_tick<=rx_tick;
            master_cod<=rx_cod;
            master_addr<=rx_address;master_sync<=rx_sync;master_lt<=rx_lt;fhs_clk27_2<=rx_clock;
        end else if(sample_valid) pending<=0;
        if(page_candidate) anchor_phase<=AUTO_PAGE_SCAN ? 1'b0 : slot_phase;
    end
    wire connection_abort=!calibrated || timing_gap || !tick_source_ok || first_poll_expired ||
                          (AUTO_PAGE_SCAN && !retune_allowed);
    wire cancel_timing=connection_abort || page_candidate || (AUTO_PAGE_SCAN && second_abort);
    wire tx_cancel_timing=EARLY_PAGE_TX_STOP && AUTO_WINDOW ?
        connection_abort || (candidate && fhs_window) || second_abort : cancel_timing;
    wire rf_cancel_timing=EARLY_PAGE_RF_STOP && AUTO_WINDOW && EARLY_PAGE_TX_STOP ? tx_cancel_timing : cancel_timing;
    wire link_abort=AUTO_WINDOW ? connection_abort : cancel_timing;
    wire rf_fhs_start;
    generate if(RF_FHS_DEFER) begin : staged_fhs
        reg handoff_pending;
        always @(posedge radio_clk) begin
            if(!radio_rstn || !active || cancel_timing || !rf_locks_ok) handoff_pending<=0;
            else if(page_verified) handoff_pending<=1;
            else if(sample_valid) handoff_pending<=0;
        end
        assign rf_fhs_start=handoff_pending && sample_valid && rf_locks_ok;
    end else begin : direct_fhs
        assign rf_fhs_start=page_verified;
    end endgenerate
    wire tx_fhs_start=RF_FHS_DEFER && TX_FHS_DEFER ? rf_fhs_start : page_verified;
    wire second_id_drained=tx_packet_live && locked && !connection_phase && tx_drained && drained_tick==id_start_tick;
    wire [7:0] scan_open_diag={scan_epoch_ok, (scan_tune && scan_window_ready),
        (scan_tune && !rf_locks_ok),scan_tune,scan_reservation,scan_active,tick_jump,!tick_source_ok};
    assign page_diag=WINDOW_RADIO ? {scan_open_diag,scan_diag,second_id_drained,(candidate && fhs_window),first_done,first_request,page_id_seen} : 19'd0;
    always @(posedge radio_clk) begin
        first_poll_expired<=0;
        if(!radio_rstn || !active || cancel_timing || !context_valid) awaiting_first_poll<=0;
        else if(second_id_drained) begin
            awaiting_first_poll<=1;
            first_poll_deadline<=id_start_tick[DEADLINE_WIDTH-1:0]+FIRST_POLL_SAMPLES;
        end else if(poll_verified) awaiting_first_poll<=0;
        else if(awaiting_first_poll && sample_valid && sample_tick[DEADLINE_WIDTH-1:0]==first_poll_deadline) begin
            awaiting_first_poll<=0;
            first_poll_expired<=1;
        end
    end
    wire [3:0] connection_ctrl;
    assign rf_slot_valid = connection_allowed && slot_ok;
    assign rf_slot_missed = connection_allowed && slot_missed;
    reg [3:0] handoff_ctrl;
    reg handoff_valid;
    always @(posedge radio_clk) begin
        if(!radio_rstn || !active || !retune_allowed || second_abort || (!context_valid && !second_active)) handoff_valid<=0;
        else if(second_ready) begin handoff_valid<=1;handoff_ctrl<=scan_ctrl;end
    end
    wire [3:0] connection_parked=AUTO_PAGE_SCAN && active && retune_allowed && connection_phase && handoff_valid ?
        handoff_ctrl : legacy_ctrl_in;
    assign ctrl_in = WINDOW_RADIO ? window_ctrl :
                     (connection_allowed ? connection_ctrl : scan_ctrl);
    wire rf_settled,reservation_tuned;
    wire [27:0] tuned_tag;
    reg await_afh_result;
    reg [27:0] afh_rx_tag;
    wire ack_context=radio_rstn && active && connection_allowed && locked && !rf_slot_missed && !link_abort;
    assign peer_header_valid=ack_context && !rx_sealed_failed && !awaiting_first_poll && !recovering && !replace_slot &&
        poll_window && slot_confirmed && packet_in_window && (null_decoded || poll_decoded || acl_header);
    assign peer_type=peer_header_valid ? ((dh1_header || (sealed_head && sealed_dh1_header)) ? 4'h4 : (dm1_header || sealed_head) ? 4'h3 : poll_decoded ? 4'h1 : 4'h0) : 4'h0;
    assign peer_arqn=peer_header_valid && (sealed_head ? sealed_arqn : header_arqn);
    assign peer_flow=peer_header_valid && (sealed_head ? sealed_flow : header_flow);
    wire valid_null=peer_header_valid && null_decoded;
    wire afh_ack=!EXTERNAL_AFH_CONTROL && await_afh_result && afh_accepted && ack_context &&
        poll_slot_tag==afh_rx_tag && sample_tick-slot_tick<SLOT_SAMPLES;
    wire dm1_reply,dm1_ack,dm1_stored,afh_same_seqn;
    wire seq_tx_next,seq_rx_next,seq_rx_seen,seq_rx_pending,seq_queue_next,seq_queue_seen;
    wire link_live=active && context_valid && connection_phase && !link_abort;
    generate if(DM1_QUEUE) begin : ordinary_dm1
        assign dm1_live=link_live;
        wire ordinary=((valid_dm1 && !afh_decoded) || valid_dh1) && ack_context && !air_locked;
        wire select_dh1=MIXED_ACL && plain_dh1_candidate[225];
        br_acl_queue queue(
            .clk(radio_clk),.rst_n(radio_rstn),.live(dm1_live),
            .rx_valid(ordinary),.rx_seqn(select_dh1 ? plain_dh1_candidate[224] : rx_dm1_seqn),.rx_dh1(select_dh1),
            .rx_data(select_dh1 ? plain_dh1_candidate[223:0] : {80'd0,rx_dm1_data}),
            .take(dm1_take),.afh_commit(afh_ack),.afh_seqn(rx_afh_seqn),
            .valid(dm1_valid),.seqn(dm1_seqn),.dh1(acl_rx_ext[80]),.data({acl_rx_ext[79:0],dm1_data}),.level(dm1_level),
            .reply(dm1_reply),.ack(dm1_ack),.stored(dm1_stored),.duplicate(),.conflict(),.afh_same_seqn(afh_same_seqn),
            .accepted_once(seq_queue_seen),.next_payload_seqn(seq_queue_next));
    end else begin : no_dm1_queue
        assign {seq_queue_seen,seq_queue_next}=2'd0;
        assign dm1_live=1'b0;
        assign acl_rx_ext=81'd0;
        assign afh_same_seqn=1'b0;
        assign {dm1_reply,dm1_ack,dm1_stored}=3'd0;
        assign {dm1_valid,dm1_seqn,dm1_level,dm1_data}=149'd0;
    end endgenerate
    reg have_accepted_afh,last_afh_seqn,last_afh_mode;
    reg [31:0] last_afh_instant;
    reg [79:0] last_afh_map;
    reg [27:0] last_afh_tag;
    wire [27:0] cache_age=reservation_clock-last_afh_tag;
    wire repeat_afh=!EXTERNAL_AFH_CONTROL && rx_afh_verified && have_accepted_afh &&
        rx_afh_seqn==last_afh_seqn && rx_afh_instant==last_afh_instant &&
        rx_afh_mode==last_afh_mode && rx_afh_map==last_afh_map;
    wire afh_conflict=!EXTERNAL_AFH_CONTROL && rx_afh_verified && afh_same_seqn && !repeat_afh;
    wire submit_air_afh=rx_afh_verified && !repeat_afh && !afh_same_seqn;
    always @(posedge radio_clk) begin
        if(!radio_rstn || !active || !context_valid || !connection_allowed || link_abort ||
            dm1_stored || (launch_window && cache_age[27])) have_accepted_afh<=0;
        else if(afh_ack) begin
            have_accepted_afh<=1;
            last_afh_tag<=afh_rx_tag;
            last_afh_seqn<=rx_afh_seqn; last_afh_mode<=rx_afh_mode;
            last_afh_instant<=rx_afh_instant; last_afh_map<=rx_afh_map;
        end
    end
    always @(posedge radio_clk) begin
        if(!ack_context || launch_window || early_open || afh_accepted || afh_rejected)
            await_afh_result<=0;
        else if(!EXTERNAL_AFH_CONTROL && submit_air_afh) begin
            await_afh_result<=1;
            afh_rx_tag<=poll_slot_tag;
        end
    end
    generate if(DM1_RX_ARQ && DM1_QUEUE && !EXTERNAL_AFH_CONTROL) begin : rx_arq
        br_dm1_rx_arq history(
            .clk(radio_clk),.rst_n(radio_rstn),.live(link_live),.permit(ack_context && !recovering && !sealed_active),
            .rx_open(launch_window && replace_slot),.header_valid(peer_header_valid),
            .crc_header(acl_header),.seqn(header_seqn),.accepted(dm1_stored || afh_ack),
            .duplicate(rx_duplicate),.retained(rx_retained),.accepted_once(seq_rx_seen),
            .next_payload_seqn(seq_rx_next),.unresolved(seq_rx_pending));
    end else begin : legacy_rx_arq
        assign {seq_rx_seen,seq_rx_next,seq_rx_pending}=3'd0;
        assign {rx_duplicate,rx_retained}=2'd0;
    end endgenerate
    reg reply_pending,reply_started;
    wire sealed_started,sealed_pending,sealed_next,sealed_reply,sealed_ack,sealed_duplicate,sealed_retained;
    wire valid_resume=resume_body && acl_window && !replace_slot && (!tx_dm1_occupied || resume_wait) &&
                      ((sealed_seqn==sealed_next) != resume_received);
    assign rx_resume_offer=RESUME_ENABLED && stop_hold && rx_sealed_offer;
    wire block_submit,arq_rejected;
    wire clear_known=MIXED_ACL && DM1_TX_ARQ && DM1_TX && WINDOW_RADIO && link_live && ack_context &&
                     !recovering && !awaiting_first_poll && seq_rx_seen && seq_queue_seen && seq_rx_next==seq_queue_next;
    wire clear_queued=seq_rx_pending || dm1_valid;
    wire clear_busy=clear_queued || dm1_stored || afh_ack;
    generate if(SEALED_RX_ENABLED) begin : authenticated_rx
        reg armed,started,failed,initial_seqn,open_q,last_positive,prior_positive;
        reg [31:0] held_epoch;
        reg [2:0] held_lt;
        wire changed=armed && (!air_live || (locked_session && !air_enable) || held_epoch!=rx_sealed_epoch || held_lt!=master_lt);
        wire can_start=clear_known && !clear_busy && !receiving_dm1 && !acl_header && !await_afh_result && |rx_sealed_epoch;
        wire first=air_live && !armed;
        wire exhausted;
        assign air_diag={!link_live,!radio_rstn,changed,first && !can_start,first && tx_dm1_occupied,
            (first && submit_valid && (block_submit || arq_rejected)) ||
            (air_selected && air_tx_valid && (!air_meta[4] || block_submit || arq_rejected)),
            air_locked && tx_dm1_occupied && !encrypted_owner && !stop_hold,
            armed && tx_sealed_abort,armed && exhausted && !sealed_pending,
            recovering,!locked,!connection_allowed,rf_slot_missed,!active,link_abort,failed};
        assign sealed_active=air_live || armed || failed;
        assign sealed_started=started;
        assign rx_sealed_failed=failed || changed;
        reg stopped,stop_shape,have_start,start_tid,waiting_ack,await_fresh;
        assign resume_wait=RESUME_TX_ENABLED && waiting_ack;
        reg [31:0] start_ticket;
        wire resume_match=resume_marker && stop_hold && resume_received && !resume_wait && !start_tid &&
            air_resume_ticket==start_ticket && selected_meta=={1'b1,seq_tx_next,master_lt} &&
            !air_tx_dh && air_tx_data[7:3]==5'd2 && air_tx_data[1:0]==2'd3;
        wire resume_load=resume_match && submit_valid && arq_ready && !block_submit && !arq_rejected;
        wire start_decision;
        assign start_decision=RESUME_ENABLED && rx_stop_auth==2'b01;
        wire transition_idle=air_selected && !air_tx_valid;
        wire start_ready=stop_hold && !resume_received && !tx_dm1_occupied && transition_idle;
        wire class_ok=!rx_verdict_valid || ((start_decision==stop_hold) && (!start_decision || (start_ready && !rx_mic_ok)));
        assign resume_received=RESUME_ENABLED && have_start;
        wire stop_decision;
        assign stop_decision=STOP_ENABLED && rx_stop_auth[1];
        wire stop_ready=stop_shape && !stop_hold && arq_ready && transition_idle;
        assign stop_commit=stop_decision && rx_sealed_commit;
        assign stop_hold=STOP_ENABLED && stopped;
        always @(posedge radio_clk) begin
            if(!radio_rstn || !link_live || !armed) begin
                stopped<=0;stop_shape<=0;have_start<=0;
                waiting_ack<=0;start_tid<=0;start_ticket<=0;await_fresh<=0;
            end else begin
                if(rx_sealed_offer && rx_sealed_ready) begin
                    stop_shape<=!rx_sealed_data[256] && rx_sealed_data[7:3]==5'd1 && rx_sealed_data[1:0]==2'd3;
                    if(rx_resume_offer) start_tid<=rx_sealed_data[8];
                end
                if(resume_load) waiting_ack<=1;
                if(rx_sealed_commit) await_fresh<=0;
                if(resume_ack) begin
                    stopped<=0;have_start<=0;waiting_ack<=0;start_ticket<=0;await_fresh<=1;
                end
                if(stop_commit) begin stopped<=1;have_start<=0;end
                if(start_decision && rx_sealed_commit)begin have_start<=1;start_ticket<=rx_sealed_ticket;end
            end
        end
        assign block_submit=rx_sealed_failed || ((stop_hold || resume_marker) ? !resume_match :
            (armed ? !selected_meta[4] : selected_meta[4] && !can_start));
        wire permit=ack_context && !recovering && !replace_slot && !awaiting_first_poll && !rx_sealed_failed;
        always @(posedge radio_clk) begin
            if(!radio_rstn || !link_live) begin
                armed<=0;started<=0;failed<=0;open_q<=0;
            end else begin
                started<=armed;
                open_q<=armed && launch_window && replace_slot;
                if(first && !failed) begin
                    if(!can_start || tx_dm1_occupied || (submit_valid && (block_submit || arq_rejected))) failed<=1;
                    else begin
                        armed<=1;initial_seqn<=seq_rx_next;held_epoch<=rx_sealed_epoch;held_lt<=master_lt;
                    end
                end
                if(air_fault) failed<=1;
                if(air_locked && tx_dm1_occupied && !encrypted_owner && !stop_hold) failed<=1;
                if(air_selected && air_tx_valid && (!air_meta[4] || block_submit || arq_rejected)) failed<=1;
                if(changed || (armed && (tx_sealed_abort || exhausted && !sealed_pending))) failed<=1;
            end
        end
        br_sealed_rx_gate #(.SLOT_SAMPLES(SLOT_SAMPLES)) gate(
            .clk(radio_clk),.rst_n(radio_rstn),.live(link_live && armed),.permit(permit),
            .epoch(rx_sealed_epoch),.lt_addr(master_lt),.initial_seqn(initial_seqn),.open_slot(open_q),
            .slot_tag(poll_slot_tag),.slot_tick(slot_tick),.sample_tick(sample_tick),
            .header_valid(peer_header_valid && sealed_head),.crc_ok(valid_resume ||
                (valid_sealed && (stop_hold ? !resume_received && sealed_seqn!=sealed_next :
                     !await_fresh || sealed_seqn==sealed_next))),
            .rx_seqn(sealed_head ? header_seqn : sealed_seqn),.rx_data({sealed_dh1,sealed_data}),
            .offer_ready(rx_sealed_ready),.offer(rx_sealed_offer),.pending(sealed_pending),
            .ticket(rx_sealed_ticket),.candidate_data(rx_sealed_data),.candidate_seqn(rx_sealed_seqn),
            .verdict_valid(rx_verdict_valid),.verdict_ticket(rx_verdict_ticket),.mic_ok(rx_mic_ok || start_decision),
            .reply_ready(class_ok && !reply_pending && !tx_sealed_abort && (!stop_decision || stop_ready)),.reply(sealed_reply),.ack(sealed_ack),
            .commit(rx_sealed_commit),.duplicate(sealed_duplicate),.aborted(rx_sealed_abort),
            .next_seqn(sealed_next),.exhausted(exhausted));
        assign rx_sealed_retire=sealed_pending && sealed_reply;
        assign sealed_retained=prior_positive && header_seqn!=sealed_next;
        always @(posedge radio_clk) begin
            if(!radio_rstn || !link_live || !armed || recovering || !ack_context || rx_sealed_failed) begin
                last_positive<=0;prior_positive<=0;
            end else if(launch_window && replace_slot) begin
                prior_positive<=last_positive;last_positive<=0;
            end else if(sealed_reply) last_positive<=sealed_ack;
            else if(poll_verified) last_positive<=sealed_retained;
        end
    end else begin : clear_only
        assign air_diag=16'd0;
        assign sealed_started=0;
        assign {stop_hold,stop_commit,resume_received,resume_wait}=4'd0;
        assign {sealed_active,sealed_pending,sealed_next,sealed_reply,sealed_ack,sealed_duplicate,sealed_retained,block_submit}=8'd0;
        assign {rx_sealed_offer,rx_sealed_seqn,rx_sealed_commit,rx_sealed_retire,rx_sealed_abort,rx_sealed_failed}=6'd0;
        assign rx_sealed_ticket=0;
        assign rx_sealed_data=0;
    end endgenerate
    wire clear_ack=afh_ack || repeat_afh || dm1_ack || rx_duplicate || (poll_verified && rx_retained);
    wire positive_ack=sealed_active ? (sealed_ack || (poll_verified && sealed_retained)) : clear_ack;
    wire verified_reply=sealed_active ? !rx_sealed_failed && (poll_verified || sealed_reply) :
                                      (poll_verified || clear_ack || dm1_reply || afh_conflict);
    wire reply_request,reply_arqn;
    wire [63:0] reply_slot_tick,offered_null_start,offered_null_due;
    wire [27:0] reply_poll_tag;
    generate if(WINDOW_RADIO) begin : window_reply
        reg valid,arqn;
        reg [63:0] anchor;
        reg [27:0] tag;
        always @(posedge radio_clk) begin
            valid<=ack_context && verified_reply;
            arqn<=positive_ack;
            anchor<=slot_tick;
            tag<=poll_slot_tag;
        end
        assign reply_request=valid && ack_context && (!sealed_active || (!replace_slot && !recovering && !rx_sealed_failed && tag==poll_slot_tag));
        assign reply_arqn=arqn;
        assign reply_slot_tick=anchor;
        assign reply_poll_tag=tag;
        if(PREPARE_NULL_JOB) begin : with_job_time
            reg [63:0] offered_start,offered_due;
            always @(posedge radio_clk) begin
                offered_start<=slot_tick+SLOT_SAMPLES;
                offered_due<=slot_tick+(SLOT_SAMPLES-REPLY_STAGE_AHEAD);
            end
            assign {offered_null_start,offered_null_due}={offered_start,offered_due};
        end else begin : without_job_time
            assign {offered_null_start,offered_null_due}=0;
        end
    end else begin : direct_reply
        assign reply_request=verified_reply;
        assign reply_arqn=positive_ack;
        assign reply_slot_tick=slot_tick;
        assign reply_poll_tag=poll_slot_tag;
        assign {offered_null_start,offered_null_due}=0;
    end endgenerate
    wire null_valid;
    wire [27:0] reply_tag=reply_poll_tag+28'd2;
    wire [63:0] reply_tick=WINDOW_RADIO && PREPARE_NULL_JOB ? offered_null_start : reply_slot_tick+SLOT_SAMPLES;
    localparam integer NULL_LIMIT=SLOT_SAMPLES+(126*SLOT_SAMPLES+624)/625+TX_TAIL_SAMPLES+8;
    localparam integer DM1_LIMIT=SLOT_SAMPLES+(366*SLOT_SAMPLES+624)/625+TX_TAIL_SAMPLES+8;
    localparam integer SEALED_LIMIT=SLOT_SAMPLES+(426*SLOT_SAMPLES+624)/625+TX_TAIL_SAMPLES+8;
    assign tx_sealed_capable=SEALED_ENABLED!=0;
    assign rx_sealed_capable=SEALED_RX_ENABLED!=0;
    assign resume_capable=RESUME_TX_ENABLED!=0;
    wire [4:0] submit_meta=SEALED_DM1_TX==1 ? selected_meta : 5'd0;
    wire reply_admit,reply_cancel;
    assign reply_admit=reply_request && (!SEALED_ENABLED || !reply_pending);
    wire holding_dm1,holding_sealed,reply_stop;
    wire reply_sealed;
    wire reply_seqn;
    wire [255:0] reply_payload;
    wire reply_dh1,attempt_drained;
    
    assign air_selected=SEALED_RX_ENABLED && air_enable && air_live && |rx_sealed_epoch;
    assign air_locked=locked_session || sealed_active || air_enable || air_live;
    assign tx_dm1_ready=arq_ready && !air_locked && !tx_sealed_meta[4];
    assign air_tx_ready=arq_ready && air_selected && (!stop_hold || (RESUME_TX_ENABLED && resume_received && !resume_wait));
    assign selected_meta=air_selected ? air_meta : 5'd0;
    wire clear_submit=!air_locked && tx_dm1_valid && !tx_sealed_meta[4];
    assign submit_valid=air_selected ? (air_tx_valid && air_tx_ready && air_meta[4] && (!stop_hold || resume_marker)) :
                        clear_submit;
    wire [255:0] selected_frame=air_selected ? air_tx_data : {32'd0,(MIXED_ACL ? acl_tx_ext[79:0] : 80'd0),tx_dm1_data};
    assign air_attempt=attempt_drained && encrypted_owner && air_selected;
    assign air_ack=arq_ack && encrypted_owner && air_selected;
    assign tx_dm1_acked=arq_ack && !encrypted_owner;
    always @(posedge radio_clk)begin
        if(!radio_rstn || !link_live)begin encrypted_owner<=0;locked_session<=0;end
        else begin
            if(air_selected)locked_session<=1;
            if(arq_ack)encrypted_owner<=0;
            else if(arq_ready && submit_valid && !block_submit && !arq_rejected)encrypted_owner<=air_selected;
        end
    end
    generate if(DM1_TX_ARQ && DM1_TX && WINDOW_RADIO) begin : queued_tx
        br_acl_tx_arq #(.SEALED_DM1_TX(SEALED_ENABLED),.STOP_VERDICT(STOP_ENABLED),.KEEP_ON_SKIP(SEALED_RX_ENABLED)) arq(
            .skip_slot(radio_rstn && link_live && locked && !recovering && rf_slot_missed && rf_locks_ok &&
                       air_selected && sealed_started && !stop_hold && !reply_pending && !rx_sealed_failed),
            .stop_commit(stop_commit),.stop_tid(rx_stop_auth[0]),
            .submit_meta(submit_meta),.live_lt(master_lt),.tx_sealed(reply_sealed),.tx_stop(reply_stop),.sealed_abort(tx_sealed_abort),
            .clk(radio_clk),.rst_n(radio_rstn),.live(link_live),.permit(ack_context && !recovering && !rx_sealed_failed),
            .submit(submit_valid && !block_submit),.submit_dh1(air_selected ? air_tx_dh : MIXED_ACL && acl_tx_ext[80]),
            .submit_data(selected_frame),.ready(arq_ready),
            .rejected(arq_rejected),.occupied(tx_dm1_occupied),
            .rx_open(launch_window && replace_slot),.open_tag(reservation_clock),
            .peer_valid(peer_header_valid),.peer_arqn(peer_arqn),.peer_flow(peer_flow),.peer_tag(poll_slot_tag),
            .opportunity(reply_request && !reply_pending && (!air_locked || encrypted_owner || stop_hold)),.request_tag(reply_poll_tag),.request_tick(reply_tick),
            .drained(tx_drained && reply_pending && holding_dm1),.drained_tick(drained_tick),
            .attempt_drained(attempt_drained),.selected(tx_dm1_selected),.retry(tx_dm1_retry),.acked(arq_ack),
            .tx_seqn(reply_seqn),.tx_dh1(reply_dh1),.tx_data(reply_payload),.next_payload_seqn(seq_tx_next));
    end else begin : unqueued_tx
        assign {reply_sealed,tx_sealed_abort,reply_stop}=3'd0;
        assign seq_tx_next=1'b0;
        assign attempt_drained=1'b0;
        assign {arq_ready,arq_rejected,tx_dm1_occupied,tx_dm1_retry,arq_ack}=5'd0;
        assign tx_dm1_selected=DM1_TX && !DM1_TX_ARQ && ack_context && reply_request && !reply_pending &&
            submit_valid && !submit_meta[4] && tx_dm1_data[1:0]!=0 && tx_dm1_data[7:3]<=17;
        assign reply_seqn=tx_dm1_selected && tx_dm1_seqn;
        assign reply_payload={112'd0,tx_dm1_data};
        assign reply_dh1=1'b0;
    end endgenerate
    // Pre-edge ARQ state, not a reservation. Never infer next SEQN from a NULL header or FIFO head.
    assign tx_dm1_rejected=arq_rejected || (arq_ready && submit_valid && block_submit);
    wire seq_known=sealed_active ? sealed_started && link_live && ack_context && !recovering && !rx_sealed_failed : clear_known;
    wire sealed_busy=sealed_pending || receiving_dm1 || sealed_head;
    wire rx_busy=sealed_active ? sealed_busy : clear_busy;
    // clear_handoff excludes receiving_dm1 and await_afh_result, prerequisites for dm1_stored and afh_ack.
    wire handoff_busy=sealed_active ? sealed_busy : clear_queued;
    assign sequence_state=seq_known ? {1'b1,tx_dm1_occupied || submit_valid,
                           rx_busy,sealed_active ? sealed_next : seq_rx_next,seq_tx_next} : 5'd0;
    wire [63:0] reply_limit;
    assign reply_limit=(SEALED_ENABLED && holding_sealed) ? SEALED_LIMIT : (DM1_TX && holding_dm1) ? DM1_LIMIT : NULL_LIMIT;
    always @(posedge radio_clk) begin
        if(!radio_rstn || reply_cancel || !active || !locked || !connection_allowed || link_abort || tx_sealed_abort || rx_sealed_failed || (reply_started && !rf_settled)) reply_pending<=0;
        else if(reply_admit) reply_pending<=1;
        else if((tx_drained && drained_tick==reply_tick) || sample_tick-reply_slot_tick>=reply_limit) reply_pending<=0;
    end
    always @(posedge radio_clk) begin
        if(!reply_pending || reply_admit || !radio_rstn) reply_started<=0;
        else if(null_valid) reply_started<=1;
    end
    wire hold_reply_profile=reply_pending && tuned_tag==reply_tag &&
                            (reply_started || (reservation_tuned && reservation_clock==reply_tag));
    wire diag_ready;
    generate if(AUTO_WINDOW && PREPARE_NULL_JOB) begin : first_null
        br_first_null_diag monitor(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.page_verified(page_verified),
            .poll_verified(poll_verified),.context_ok(connection_allowed && locked && !link_abort),
            .request(reply_request),.pending(reply_pending),.dac_strobe(dac_valid_i),.ready(diag_ready),.issued(null_valid),
            .dac_word(!tx1_mute && (|{dac_i,dac_q})),.drained(tx_drained),
            .offered_start(offered_null_start),.offered_due(offered_null_due),
            .dac_tick(diag_dac_tick),.drained_tick(drained_tick),.flags(null_diag));
    end else begin : without_null_diag
        assign null_diag=8'd0;
    end endgenerate
    generate if(MIXED_ACL && DM1_TX_ARQ && DM1_RX_ARQ && DM1_QUEUE && DM1_TX && WINDOW_RADIO && !EXTERNAL_AFH_CONTROL) begin : observe_acl
        br_arq_counters observer(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.page_verified(page_verified),.live(link_live),
            .selected(tx_dm1_selected),.retry(tx_dm1_retry),.attempt_drained(attempt_drained),
            .acked(arq_ack),.duplicate(rx_duplicate || sealed_duplicate),.stats(arq_stats));
    end else assign arq_stats=96'd0; endgenerate
    generate if(AUTO_WINDOW) begin : observe_id1
        br_id1_observer observer(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.active(reply_active),
            .request(first_request),.ready(first_rf_ready),.drain(raw_drain),.done(first_done),
            .issued(id_valid),.last(id_valid && id_last),.failure(first_failure),
            .word_valid(dac_valid_i && dac_valid_q && !tx1_mute && !response_owned && (|{dac_i,dac_q})),
            .diag(id1_diag));
    end else assign id1_diag=32'd0; endgenerate
    br_tracking_counters tracking(
        .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.page_verified(page_verified),
        .poll_verified(poll_verified),.sync_updated(sync_updated),.request(reply_request),
        .pending(reply_pending),.drained(tx_drained),.reply_tick(reply_tick),.drained_tick(drained_tick),
        .slot_valid(rf_slot_valid),.slot_missed(rf_slot_missed),.sync_expired(sync_expired),
        .sync_recovered(sync_recovered),.afh_accepted(afh_accepted),.afh_rejected(afh_rejected),
        .afh_active(afh_active),.discontinuity(timing_gap || !tick_source_ok),
        .slot_tag(reservation_clock),.rx_tag(poll_slot_tag),.target(reservation_channel),
        .channel(window_channel),.rx_channel(poll_channel),.window(window_ctrl[3:1]),.stats(track_stats));
    // An inquiry word can only be accepted while response_owned is asserted. Held data and the DAC tail still block idle.
    assign tx_idle=!page_busy && !inquiry_tracking && !reply_active && !reply_pending && !second_active && !response_owned && !first_request && !page_verified && !reply_admit && !inquiry_start;
    reg packet_owned,second_selected,reply_selected,inquiry_selected;
    reg stop_latched;
    always @(posedge radio_clk) begin
        if(!radio_rstn || !link_live) stop_latched<=0;
        else if(rx_sealed_failed || air_fault) stop_latched<=1;
    end
    assign air_stop=!radio_rstn || !link_live || stop_latched;
    reg start_received_q,start_ack_inflight,start_ack_complete;
    wire clear_start=dm1_stored && valid_dm1 && rx_dm1_data[1:0]==3 &&
                     rx_dm1_data[7:3]==17 && rx_dm1_data[15:8]==8'h22;
    wire clear_context=link_live && locked && !recovering && !air_locked;
    always @(posedge radio_clk) begin
        if(!radio_rstn || !clear_context) begin
            start_received_q<=0;
            start_ack_inflight<=0;
            start_ack_complete<=0;
        end else begin
            start_received_q<=clear_start;
            if(dm1_stored || afh_ack) begin
                start_ack_inflight<=0;
                start_ack_complete<=0;
            end else if(start_received_q) begin
                start_ack_inflight<=reply_admit && reply_arqn && !tx_dm1_selected && !replace_slot;
            end else if(start_ack_inflight) begin
                if(!reply_pending || reply_cancel || replace_slot || !ack_context ||
                   !rf_locks_ok || sample_tick-reply_slot_tick>=reply_limit ||
                   (reply_started && !rf_settled)) start_ack_inflight<=0;
                else if(tx_drained) begin
                    start_ack_inflight<=0;
                    start_ack_complete<=reply_started && !holding_dm1 && drained_tick==reply_tick;
                end
            end
        end
    end
    wire clear_handoff=start_ack_complete && clear_known && !receiving_dm1 && !acl_header &&
                       !await_afh_result && !clear_submit && !replace_slot && rf_locks_ok;
    assign air_idle=tx_idle && !tx_dm1_occupied && !handoff_busy && !reply_pending &&
                    (air_live ? sealed_started : clear_handoff);
    assign air_seq={seq_tx_next,sealed_started ? sealed_next : seq_rx_next};
    wire secure_reply=tx_packet_live && reply_selected && !inquiry_selected && !second_selected &&
        reply_pending && air_selected && sealed_started && !air_fault && !rx_sealed_failed && !tx_sealed_abort;
    assign packet_encrypted=secure_reply && holding_dm1 && holding_sealed && encrypted_owner;
    br_reply_owner reply_owner(radio_clk,radio_rstn,ack_context,tx_sealed_abort,reply_admit,
        tx_dm1_selected,reply_sealed,reply_stop,stop_hold,encrypted_owner,secure_reply,
        holding_dm1,holding_sealed,control_only);
    wire task_authorized=radio_rstn && enable && rf_owned && issued_valid &&
        issued_id!=0 && mode_epoch!=0;
    wire page_authorized=task_authorized && !response_owned && !tx_cancel_timing;
    wire page_phase_active=second_selected ? second_active : reply_active;
    assign reply_cancel=reply_pending && (!reply_selected || !tx_packet_live);
    wire selected_live=inquiry_selected ? response_owned && task_authorized && !connection_phase :
        page_authorized && (reply_selected ? connection_phase && reply_pending : page_phase_active && !connection_phase);
    assign tx_packet_live=packet_owned && selected_live &&
        tx_packet_id==issued_id && tx_packet_epoch==mode_epoch;
    always @(posedge radio_clk) begin
        if(!radio_rstn) begin
            packet_owned<=0;
            second_selected<=0;reply_selected<=0;inquiry_selected<=0;
            tx_packet_id<=0;
            tx_packet_epoch<=0;
        end else if(inquiry_start) begin
            packet_owned<=task_authorized && !tx_path_busy && !packet_owned && !connection_phase &&
                !first_request && !page_verified && !reply_admit;
            inquiry_selected<=1;
            second_selected<=0;
            reply_selected<=0;
            tx_packet_id<=issued_id;
            tx_packet_epoch<=mode_epoch;
        end else if(first_request || page_verified || reply_admit) begin
            inquiry_selected<=0;
            packet_owned<=page_authorized && !tx_path_busy && !packet_owned &&
                (reply_admit ? connection_phase && !reply_pending && !first_request && !page_verified : first_request ^ page_verified);
            reply_selected<=reply_admit;
            second_selected<=page_verified;
            tx_packet_id<=issued_id;
            tx_packet_epoch<=mode_epoch;
        end else if(!tx_packet_live || first_done || second_id_drained || (reply_selected && tx_drained)) packet_owned<=0;
    end
    wire page_cancel=(reply_active && !first_request && (second_selected || !tx_packet_live)) ||
        (second_active && !connection_phase && (!second_selected || !tx_packet_live));
    br_page_tx1 #(.SEALED_DM1_TX(SEALED_ENABLED),.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),.TX_TAIL_SAMPLES(TX_TAIL_SAMPLES),.WINDOW_TX(WINDOW_RADIO),.AUTO_WINDOW(AUTO_WINDOW),.TX_PAYLOAD_BANK(TX_PAYLOAD_BANK),.SPLIT_PAGE_PERMIT(SPLIT_PAGE_PERMIT),.TX_PHASE_COMMIT(TX_PHASE_COMMIT),.CACHE_DAC_EPOCH(CACHE_DAC_EPOCH),.SPLIT_NULL_DEADLINE(SPLIT_NULL_DEADLINE),.TRUST_TIMEKEEPER_TICK(AUTO_WINDOW && USE_TIME_DISCONTINUITY && TRUST_TX_TIMEKEEPER_TICK),.PREPARED_NULL_JOB(PREPARE_NULL_JOB),.ADI_PIPE_SAMPLES(TX_PIPE_SAMPLES),.RADIO_CADENCE(RADIO_CADENCE)) tx1 (
        .reply_sealed(reply_sealed),.reply_abort(reply_cancel || tx_sealed_abort || rx_sealed_failed),
        .reply_dm1(tx_dm1_selected && !reply_dh1),.reply_dh1(tx_dm1_selected && reply_dh1),.reply_seqn(reply_seqn),.reply_payload(reply_payload),
        .time_discontinuous(time_discontinuous),.offered_null_start(offered_null_start),.offered_null_due(offered_null_due),
        .connection_context_ok(context_valid && !connection_abort),.first_id_rf_ready(first_rf_ready && !connection_abort),
        .radio_clk(radio_clk),.radio_rstn(radio_rstn),.enable(enable),.rf_owned(rf_owned),
        .sample_valid(sample_valid),.sample_gap(tx_cancel_timing || page_cancel),.sample_tick(sample_tick),.anchor_tick(first_request ? first_anchor : packet_tick),
        .raw_drain(raw_drain),.first_id_start(first_request),.first_id_done(first_done),.tx1_mute(page_mute),.tx_word_valid(page_word),.tx_path_busy(page_busy),.null_valid(null_valid),.diag_ready(diag_ready),.diag_dac_tick(diag_dac_tick),.reply_request(reply_admit),.reply_arqn(reply_arqn),.poll_slot_tick(reply_slot_tick),.poll_slot_tag(reply_poll_tag),.sync_word(master_sync),
        .lt_addr(master_lt),.central_uap(master_addr[31:24]),.reply_rf_ready(locked && hold_reply_profile && rf_settled),
        .fhs_start(tx_fhs_start),.locked(context_valid || reply_active),.local_dac(local_dac),
        .page_rf_ready(AUTO_PAGE_SCAN ? (first_rf_ready || second_ready) : page_rf_ready && locked),
        .dac_enable_i(dac_enable_i),.dac_enable_q(dac_enable_q),.dac_valid_i(dac_valid_i),.dac_valid_q(dac_valid_q),
        .legacy_i(legacy_i),.legacy_q(legacy_q),.dac_i(page_dac_i),.dac_q(page_dac_q),.id_i(id_i),.id_q(id_q),
        .id_valid(id_valid),.id_bit(id_bit),.id_last(id_last),.id_start_tick(id_start_tick),
        .tx_drained(tx_drained),.drained_tick(drained_tick),.connection_allowed(connection_allowed),.connection_phase(connection_phase),
        .bb_permit(page_permit),.bb_strobe(page_strobe),.bb_tick(bb_tx_tick),.bb_i(page_bb_i),.bb_q(page_bb_q),
        .converted_valid(converted_valid && !response_owned),.converted_tick(converted_tick),.converted_i(converted_i),.converted_q(converted_q));
    wire [1:0] window_locks;
    wire [1:0] scheduler_locks = WINDOW_RADIO ? window_locks : {tx_lock_pin,rx_lock_pin};
    br_connection_rf #(.LOCK_INPUTS_SYNCED(WINDOW_RADIO),.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),.GUARD_SAMPLES(GUARD_SAMPLES),
        .MAX_UNOBSERVED_PAIRS(MAX_UNOBSERVED_PAIRS),.RECOVERY_PAIRS(RECOVERY_PAIRS),.WINDOW_RADIO(WINDOW_RADIO),.HOP_WORKER_CDC(HOP_WORKER_CDC),.CACHE_PREVIEW_BOUNDARY(CACHE_PREVIEW_BOUNDARY),.CACHE_PHASE_GEOMETRY(CACHE_PHASE_GEOMETRY),.PHASE_WORKER_CDC(PHASE_WORKER_CDC),.STAGE_HOP_REQUEST(STAGE_HOP_REQUEST),.LOCAL_AFH_VALIDATOR(LOCAL_AFH_VALIDATOR),.AFH_PAIR_LOOKAHEAD(AFH_PAIR_LOOKAHEAD)) rf (
        .clk(radio_clk),.rst_n(radio_rstn),.ctrl_clk(axi_clk),.ctrl_rstn(worker_ctrl_ready),.worker_rf_ready(worker_rf_ready),.enable(enable),.rf_owned(rf_owned),
        .sample_valid(sample_valid),.sample_gap(rf_cancel_timing),.sample_tick(sample_tick),.anchor_tick(packet_tick),
        .fhs_start(rf_fhs_start),.fhs_verified(rf_fhs_start),.slot_phase(anchor_phase),
        .observe(poll_verified || valid_null || valid_dm1 || valid_dh1 || valid_sealed || valid_resume || rx_duplicate || recovery_observation),.observe_begin(found_body && decoder_mode[1]),.observed_tag(poll_slot_tag),.observed_tick(poll_tick),
        .recovering(recovering),.sync_recovered(sync_recovered),.recovery_rx_slot(qualified_recovery),
        .rx_preview(qualified_preview),.candidate_preview(candidate_preview),.rx_edge_tick(rx_edge_tick),
        .sync_updated(sync_updated),.sync_expired(sync_expired),
        .afh_submit(EXTERNAL_AFH_CONTROL ? afh_submit : submit_air_afh),
        .afh_mode(EXTERNAL_AFH_CONTROL ? afh_mode : rx_afh_mode),
        .afh_instant(EXTERNAL_AFH_CONTROL ? afh_instant : rx_afh_instant),
        .afh_map(EXTERNAL_AFH_CONTROL ? afh_map : rx_afh_map),
        .afh_accepted(afh_accepted),.afh_rejected(afh_rejected),.afh_active(afh_active),
        .fhs_clk27_2(fhs_clk27_2),.fhs_lap(master_addr[23:0]),.fhs_uap(master_addr[31:24]),
        .retune_allowed(retune_allowed && connection_allowed && !listening && !early_open && !launch_window && !hold_reply_profile),.tuned_tag(tuned_tag),.rf_settled(rf_settled),.reservation_tuned(reservation_tuned),.rf_locks_ok(rf_locks_ok),.rx_lock_pin(scheduler_locks[0]),.tx_lock_pin(scheduler_locks[1]),
        .legacy_ctrl_in(connection_parked),.ctrl_in(connection_ctrl),.locked(locked),
        .rf_slot_valid(qualified_slot_ok),.rf_slot_missed(qualified_slot_missed),
        .candidate_valid(candidate_valid),.candidate_missed(candidate_missed),.candidate_recovery(candidate_recovery),
        .reservation_valid(reservation_valid),.reservation_clock(reservation_clock),
        .reservation_channel(reservation_channel),.profile_valid(profile_cached),
        .profile_clock(profile_clock),.profile_channel(profile_channel),.profile_slot(profile_slot),
        .window_tune(connection_tune),.window_target(connection_target),.window_ready(window_ready),.window_channel(window_channel),
        .next_window_tune(next_connection_tune),.next_window_target(next_connection_target));
    generate if(WINDOW_RADIO) begin : digital_radio
        wire front_valid;
        br_first_poll_observer poll_observer(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.page_verified(page_verified),
            .second_id_drained(second_id_drained),.waiting(awaiting_first_poll),.expired(first_poll_expired),
            .rx_slot(rf_slot_valid && !reservation_clock[1]),.rx_missed(rf_slot_missed && !reservation_clock[1]),
            .window_open(poll_window),.locks(window_locks),.candidate(found_body && decoder_mode[1]),
            .header_diag(header_diag),.decoded(poll_decoded),.outside(valid_header && locked && !packet_in_window),
            .accepted(poll_verified),.diag(poll_diag));
        br_slot_observer slot_observer(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.sample_valid(sample_valid),
            .ctrl_in(window_ctrl),.channel(window_channel),.rx_locked(window_locks[0]),
            .tx_locked(window_locks[1]),.rf_ready(window_ready),.diag(slot_diag));
        br_slot_history slot_history(
            .clk(radio_clk),.rst_n(radio_rstn),.enable(enable),.sample_valid(sample_valid),
            .ctrl_in(window_ctrl),.channel(window_channel),.rx_locked(window_locks[0]),
            .tx_locked(window_locks[1]),.rf_ready(window_ready),.diag(history_diag),.history_active(history_active));
        wire [63:0] front_tick;
        wire [15:0] front_i,front_q,center_i,center_q;
        wire [31:0] side_i,side_q;
        wire [1:0] side_valid;
        assign front_i=selected_rx==1 ? side_i[15:0] : selected_rx==2 ? side_i[31:16] : center_i;
        assign front_q=selected_rx==1 ? side_q[15:0] : selected_rx==2 ? side_q[31:16] : center_q;
        br_window_radio #(.RX_BANK(THREE_RX),.RX_LOG_TAPS(!SHARED_SCAN && HALF_SLOT_SAMPLES==15625 ? 6 : 5),.SAMPLE_HZ(3200*HALF_SLOT_SAMPLES),.GUARD_SAMPLES(GUARD_SAMPLES),.DUAL_TUNE(1),.GRANT_LOOKAHEAD(GRANT_LOOKAHEAD),.TX_PAYLOAD_BANK(TX_PAYLOAD_BANK)) front (
            .clk(radio_clk),.rst_n(radio_rstn),.enable(active && retune_allowed),.profiles_ready(window_profiles_ready),
            .rx_lock(rx_lock_pin),.tx_lock(tx_lock_pin),.sample_valid(sample_valid),.sample_gap(timing_gap),
            .tune(scan_tune),.channel(scan_target),.connection_owner(connection_phase),
            .connection_tune(connection_tune),.connection_channel(connection_target),
            .next_tune(next_scan_tune),.next_channel(next_scan_target),
            .next_connection_tune(next_connection_tune),.next_connection_channel(next_connection_target),
            .scan_ready(scan_window_ready),.connection_ready(connection_window_ready),
            .ctrl_in(window_ctrl),.lock_sample(window_locks),.active_channel(window_channel),.rf_ready(window_ready),
            .sample_tick(sample_tick),.adc_valid_i(adc_valid_i),.adc_valid_q(adc_valid_q),.adc_i(adc_i),.adc_q(adc_q),
            .rx_valid(front_valid),.rx_tick(front_tick),.bb_rx_i(center_i),.bb_rx_q(center_q),
            .side_valid(side_valid),.side_i(side_i),.side_q(side_q),
            .tx_permit(bb_tx_permit),.tx_strobe(bb_tx_strobe),.tx_tick(bb_tx_tick),.bb_tx_i(bb_tx_i),.bb_tx_q(bb_tx_q),
            .dac_valid(converted_valid),.dac_tick(converted_tick),.dac_i(converted_i),.dac_q(converted_q));
        wire rx_inputs_ok=tick_source_ok && adc_valid_i==sample_valid && adc_valid_q==sample_valid;
        wire live_rx=rx_inputs_ok && window_ready;
        wire front_below_level;
        br_rx_level threshold(.adc_i(front_i),.adc_q(front_q),.below_level(front_below_level));
        reg sampled_ok,sampled_valid,sampled_below_level;
        reg [2:0] sampled_mode;
        reg [4:0] sampled_phase;
        reg [27:0] sampled_slot;
        reg [63:0] sampled_tick;
        reg [15:0] sampled_i,sampled_q;
        always @(posedge radio_clk) begin
            sampled_ok<=radio_rstn && live_rx;
            sampled_valid<=radio_rstn && front_valid;
            sampled_mode<=radio_rstn ? requested_rx_mode : 3'b000;
            sampled_phase<=requested_page_phase;
            sampled_slot<=poll_slot_tag;
            sampled_tick<=front_tick;
            sampled_below_level<=front_below_level;
            sampled_i<=front_i;
            sampled_q<=front_q;
        end
        br_rx_tick_cadence cadence(.clk(radio_clk),.valid(radio_rstn && front_valid),.tick(front_tick),.adjacent(iq_adjacent));
        if(THREE_RX) begin : scan_offsets
            genvar k;
            for(k=0;k<2;k=k+1) begin : lane
                wire below;
                reg valid,weak_level;
                reg [15:0] i,q;
                br_rx_level level(.adc_i(side_i[k*16+:16]),.adc_q(side_q[k*16+:16]),.below_level(below));
                always @(posedge radio_clk) begin
                    valid<=radio_rstn && side_valid[k] && front_valid;
                    i<=side_i[k*16+:16]; q<=side_q[k*16+:16]; weak_level<=below;
                end
                br_page_iq_rx #(.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES),.EXTERNAL_LEVEL(1),.EXTERNAL_TICK_CHECK(1),.PIPELINE_FHS_ABORT(1)) detector(
                    .resume_mode(1'b0),.resume_ack(1'b0),
                    .sealed_mode(1'b0),
                    .clk(radio_clk),.rst_n(radio_rstn),.page_window(1'b0),.poll_window(1'b0),.scan_window(sampled_mode==3'b100),
                    .sample_valid(valid),.tick_source_ok(sampled_ok),.adc_valid_i(valid),.adc_valid_q(valid),
                    .adc_i(i),.adc_q(q),.sample_below_level(weak_level),.sample_tick_adjacent(iq_adjacent),
                    .sample_tick(sampled_tick),.local_dac(local_dac),.page_phase(5'd0),.local_uap(8'd0),
                    .connection_sync(64'd0),.slot_clock(28'd0),.connection_lt(3'd0),.central_uap(8'd0),
                    .page_id_seen(side_id[k]),.page_id_tick(side_tick[64*k+:64]));
            end
        end
        assign iq_strobe=sampled_valid;
        assign iq_i_valid=sampled_valid;
        assign iq_q_valid=sampled_valid;
        assign iq_time_ok=sampled_ok;
        assign iq_tick=sampled_tick;
        assign iq_below_level=sampled_below_level;
        assign {iq_i,iq_q}={sampled_i,sampled_q};
        assign decoder_mode=sampled_mode;
        assign decoder_phase=sampled_phase;
        assign decoder_slot_clock=sampled_slot;
        // A buffered sample keeps its RF timestamp. Retiring its result also requires the live window.
        wire scan_rx=rx_inputs_ok && sampled_ok && scan_window_ready && page_rx_owner;
        wire link_rx=rx_inputs_ok && sampled_ok && connection_window_ready;
        // A completed ID belongs to its sampled scan epoch even if the native clock just rolled.
        wire scan_sample=iq_strobe && decoder_mode[2] && iq_time_ok;
        assign scan_diag={found_id,scan_quarter,(scan_sample && !iq_below_level),scan_sample,scan_window,(sample_valid && tick_source_ok)};
        assign scan_result_ok=scan_rx && scan_active;
        assign page_result_ok=scan_rx && !connection_phase && sampled_mode[0] && sampled_phase==requested_page_phase;
        assign link_result_ok=link_rx && sampled_mode[1] && listen_enabled && sampled_slot==poll_slot_tag;
        assign {br_valid,br_ack,br_slot_tag,br_channel,br_slot,br_active_slot}=0;
        assign {profile_cached,profile_clock,profile_channel,profile_slot}=0;
    end else begin : legacy_profiles
        assign iq_below_level=1'b0;
        assign scan_diag=6'd0;
        assign decoder_mode=requested_rx_mode;
        assign decoder_phase=requested_page_phase;
        assign decoder_slot_clock=poll_slot_tag;
        assign {scan_result_ok,page_result_ok,link_result_ok}=3'b111;
        assign iq_adjacent=1'b0;
        assign iq_strobe=sample_valid;
        assign iq_i_valid=adc_valid_i;
        assign iq_q_valid=adc_valid_q;
        assign iq_time_ok=tick_source_ok;
        assign iq_tick=sample_tick;
        assign iq_i=adc_i;
        assign iq_q=adc_q;
        assign history_active=0;
        assign history_diag=0;
        assign slot_diag=0;
        assign poll_diag=0;
        assign {window_ready,scan_window_ready,connection_window_ready,window_channel,window_ctrl}=0;
        assign {converted_valid,converted_tick,converted_i,converted_q}=0;
        br_profile_bridge bridge (
            .radio_clk(radio_clk),.radio_rstn(radio_rstn),.reservation_valid(connection_allowed ? reservation_valid : scan_reservation),
            .reservation_clock(connection_allowed ? reservation_clock : scan_tag),
            .reservation_channel(connection_allowed ? reservation_channel : scan_channel),
            .active_slot(ctrl_in[3:1]),.profile_cached(profile_cached),.profile_valid(),.profile_clock(profile_clock),
            .profile_channel(profile_channel),.profile_slot(profile_slot),.axi_clk(axi_clk),
            .axi_rstn(axi_rstn),.br_mode(br_mode),.loader_abort(loader_abort),.br_valid(br_valid),
            .br_ready(br_ready),.br_done(br_done),.br_ack(br_ack),.br_clock(br_slot_tag),
            .br_channel(br_channel),.br_slot(br_slot),.br_active_slot(br_active_slot),
            .done_clock(done_clock),.done_channel(done_channel),.done_slot(done_slot));
    end endgenerate
    assign tx_rf_ready=WINDOW_RADIO ? window_ready && (&window_locks) : page_rf_ready;
endmodule

module br_rx_slot_context (
    input wire clk,rst_n,commit,use_launch,
    input wire [63:0] launched,previewed,
    input wire [34:0] meta,
    output wire [63:0] active_tick,
    output wire [34:0] active_meta
);
    reg selected,choose_launch;
    reg [162:0] bank0,bank1;
    wire [63:0] live_launch,live_preview;
    always @(posedge clk) begin
        if(!rst_n) selected<=0;
        else if(commit) begin
            selected<=!selected;
            choose_launch<=use_launch;
        end
        if(selected) bank0<={meta,launched,previewed};
        else bank1<={meta,launched,previewed};
    end
    assign {active_meta,live_launch,live_preview}=selected ? bank1 : bank0;
    assign active_tick=choose_launch ? live_launch : live_preview;
endmodule

module br_rx_packet_window_cache (
    input wire clk,rst_n,replace_slot,new_body,raw_normal,raw_recovery,
    output wire normal_start,recovery_start
);
    reg valid,normal_ok,recovery_ok;
    always @(posedge clk) begin
        valid<=rst_n && !replace_slot;
        {normal_ok,recovery_ok}<={raw_normal,raw_recovery};
    end
    assign normal_start=rst_n && valid && !new_body && normal_ok;
    assign recovery_start=rst_n && valid && !new_body && recovery_ok;
endmodule

module br_connection_rx_windows #(parameter integer SLOT_SAMPLES=19200) (
    input wire [63:0] packet_tick,sample_tick,slot_tick,
    input wire recovering,receiving_dm1,sealed_mode,
    output wire normal_start,recovery_start,listen_time
);
    localparam integer NORMAL_START=(10*SLOT_SAMPLES+624)/625;
    localparam integer RECOVERY_START=(20*SLOT_SAMPLES+624)/625;
    localparam integer DM1_END=(380*SLOT_SAMPLES+624)/625;
    localparam integer PACKET_BITS=$clog2(RECOVERY_START+1);
    localparam integer SEALED_END=(440*SLOT_SAMPLES+624)/625;
    localparam integer SAMPLE_BITS=$clog2(SEALED_END+1);
    localparam [SAMPLE_BITS-1:0] NORMAL_END=(140*SLOT_SAMPLES+624)/625;
    localparam [SAMPLE_BITS-1:0] RECOVERY_END=(150*SLOT_SAMPLES+624)/625;
    localparam [SAMPLE_BITS-1:0] NORMAL_LEAD=(14*SLOT_SAMPLES+624)/625;
    localparam [SAMPLE_BITS-1:0] RECOVERY_LEAD=(24*SLOT_SAMPLES+624)/625;

    wire [PACKET_BITS:0] packet_delta;
    wire packet_late,packet_early;
    br_clock_tick_delta #(.BITS(PACKET_BITS)) packet_age (
        .later(packet_tick),.earlier(slot_tick),.delta(packet_delta),
        .forward_near(packet_late),.backward_near(packet_early));
    // For an early timestamp the complemented low bits give the distance minus one.
    wire [PACKET_BITS-1:0] packet_early_less_one=~packet_delta[PACKET_BITS-1:0];
    assign normal_start=(packet_late && packet_delta[PACKET_BITS-1:0]<=NORMAL_START) ||
                        (packet_early && packet_early_less_one<NORMAL_START);
    assign recovery_start=(packet_late && packet_delta[PACKET_BITS-1:0]<=RECOVERY_START) ||
                          (packet_early && packet_early_less_one<RECOVERY_START);

    wire [SAMPLE_BITS:0] sample_delta;
    wire sample_late,sample_early;
    br_clock_tick_delta #(.BITS(SAMPLE_BITS)) sample_age (
        .later(sample_tick),.earlier(slot_tick),.delta(sample_delta),
        .forward_near(sample_late),.backward_near(sample_early));
    wire [SAMPLE_BITS-1:0] deadline=receiving_dm1 ? (sealed_mode ? SEALED_END : DM1_END) : (recovering ? RECOVERY_END : NORMAL_END);
    wire [SAMPLE_BITS-1:0] lead=recovering ? RECOVERY_LEAD : NORMAL_LEAD;
    wire [SAMPLE_BITS-1:0] sample_early_less_one=~sample_delta[SAMPLE_BITS-1:0];
    assign listen_time=(sample_late && sample_delta[SAMPLE_BITS-1:0]<deadline) ||
                       (sample_early && sample_early_less_one<lead);
endmodule
module br_first_null_diag (
    input wire clk,rst_n,enable,page_verified,poll_verified,context_ok,
    input wire request,pending,dac_strobe,ready,issued,dac_word,drained,
    input wire [63:0] offered_start,offered_due,dac_tick,drained_tick,
    output reg [7:0] flags
);
    reg was_enabled,active,watching;
    reg poll_q,request_q,pending_q,context_q,strobe_q,ready_q,issued_q,word_q,drained_q;
    reg [63:0] start_q,due_q,tick_q,receipt_q,target,deadline;
    always @(posedge clk) begin
        poll_q<=poll_verified;
        request_q<=request;
        pending_q<=pending;
        context_q<=context_ok;
        strobe_q<=dac_strobe;
        ready_q<=ready;
        issued_q<=issued;
        word_q<=dac_word;
        drained_q<=drained;
        start_q<=offered_start;
        due_q<=offered_due;
        tick_q<=dac_tick;
        receipt_q<=drained_tick;
        was_enabled<=rst_n && enable;
        active<=rst_n && enable && !page_verified;
    end
    always @(posedge clk) begin
        if(!rst_n || (enable && (!was_enabled || page_verified))) begin
            flags<=0;
            watching<=0;
        end else if(active && poll_q && !flags[0]) begin
            flags<=8'h01;
            watching<=1;
        end else if(watching) begin
            if(active && flags[5] && drained_q && receipt_q==target) begin
                flags[6]<=1;
                watching<=0;
            end else if(!active || !context_q || poll_q || (flags[1] && (request_q || !pending_q))) begin
                flags[7]<=1;
                watching<=0;
            end else if(!flags[1]) begin
                if(request_q) begin
                    flags[1]<=1;
                    target<=start_q;
                    deadline<=due_q;
                end else begin
                    flags[7]<=1;
                    watching<=0;
                end
            end else if(!flags[2] && strobe_q && tick_q==deadline) begin
                flags[4:2]<={issued_q,ready_q,1'b1};
                if(!issued_q) begin
                    flags[7]<=1;
                    watching<=0;
                end
            end else if(flags[4] && strobe_q && word_q) flags[5]<=1;
        end
    end
endmodule
`default_nettype wire

module br_reply_owner(
    input wire clk,rst_n,context_ok,aborted,admit,selected,sealed_tx,stop_tx,
    input wire stop_hold,encrypted_owner,secure_reply,
    output reg holding_dm1,holding_sealed,output wire control_only
);
    reg holding_stop;
    always @(posedge clk) begin
        if(!rst_n || !context_ok || aborted) {holding_dm1,holding_sealed,holding_stop}<=0;
        else if(admit) {holding_dm1,holding_sealed,holding_stop}<={selected,sealed_tx,stop_tx};
    end
    assign control_only=secure_reply && !holding_sealed &&
        ((!holding_dm1 && !holding_stop) || (holding_dm1 && holding_stop && stop_hold && !encrypted_owner));
endmodule
