`timescale 1ns/1ps
`default_nettype none
module br_page_tx1 #(parameter integer HALF_SLOT_SAMPLES=15625, TX_TAIL_SAMPLES=0, WINDOW_TX=0, AUTO_WINDOW=0, TX_PAYLOAD_BANK=0, SPLIT_PAGE_PERMIT=0, TX_PHASE_COMMIT=0, CACHE_DAC_EPOCH=0, SPLIT_NULL_DEADLINE=0, TRUST_TIMEKEEPER_TICK=0, PREPARED_NULL_JOB=0, RADIO_CADENCE=4, ADI_PIPE_SAMPLES=2, SEALED_DM1_TX=0) (
    input wire radio_clk,radio_rstn,enable,rf_owned,sample_valid,sample_gap,fhs_start,first_id_start,locked,
    input wire [63:0] sample_tick,anchor_tick,local_dac,
    input wire reply_request,reply_arqn,reply_rf_ready,
    input wire reply_dm1,reply_dh1,reply_seqn,reply_sealed,reply_abort,
    input wire [255:0] reply_payload,
    input wire [63:0] poll_slot_tick,sync_word,offered_null_start,offered_null_due,
    input wire [27:0] poll_slot_tag,
    input wire [2:0] lt_addr,
    input wire [7:0] central_uap,
    output wire null_valid,first_id_done,tx1_mute,tx_word_valid,tx_path_busy,
    output wire diag_ready,
    output wire [63:0] diag_dac_tick,
    input wire page_rf_ready,dac_enable_i,dac_enable_q,dac_valid_i,dac_valid_q,
    input wire [15:0] legacy_i,legacy_q,
    output wire [15:0] dac_i,dac_q,id_i,id_q,
    output wire id_valid,id_bit,id_last,tx_drained,connection_allowed,connection_phase,
    output wire [63:0] id_start_tick,drained_tick,
    output wire bb_permit,bb_strobe,
    output wire [63:0] bb_tick,
    output wire [15:0] bb_i,bb_q,
    input wire converted_valid,
    input wire [63:0] converted_tick,
    input wire [15:0] converted_i,converted_q,
    input wire connection_context_ok,first_id_rf_ready,time_discontinuous,
    output wire raw_drain
);
    wire page_tx_ready,transport_ready,missing_sample;
    wire page_connection_allowed,connection_tick_ok;
    wire transport_drained,waiting_first_drain,page_first_done;
    assign raw_drain=transport_drained;
    reg was_owned;
    always @(posedge radio_clk) begin
        if(!radio_rstn) was_owned<=0;
        else was_owned<=rf_owned;
    end
    assign tx1_mute=(rf_owned || was_owned) && !page_tx_ready;
    // ADI_PIPE_SAMPLES includes the output transport from the logical DMA
    // request to the LVDS capture epoch. The default direct path uses two.
    // The digital front end returns IQ on the seventh clock including capture.
    localparam integer WINDOW_PENDING_SAMPLES=RADIO_CADENCE==2 ? 4 : 2;
    localparam integer STAGE_AHEAD=1+ADI_PIPE_SAMPLES+(WINDOW_TX ? WINDOW_PENDING_SAMPLES : 0);
    function period_expected;
        input [3:0] history;
        input strobe;
        begin
            if(RADIO_CADENCE==2)
                period_expected=(history[1:0]==1 || history[1:0]==2) && strobe==history[1];
            else period_expected=(history==1 || history==2 || history==4 || history==8) && strobe==history[3];
        end
    endfunction
    reg [3:0] requests,adc_history;
    reg [63:0] last_adc_tick;
    reg pending_start,pending_first;
    wire page_start=fhs_start || first_id_start;
    reg [63:0] pending_anchor;
    wire cadence_ok=period_expected(requests,dac_valid_i) && period_expected(adc_history,sample_valid);
    wire contiguous;
    br_tx_adc_tick_check #(.TRUST_TIMEKEEPER(TRUST_TIMEKEEPER_TICK)) check_adc_tick(
        .clk(radio_clk),.rst_n(radio_rstn),.sample_valid(sample_valid),.sample_tick(sample_tick),
        .time_discontinuous(time_discontinuous),.contiguous(contiguous));
    wire sample_timing_ok=cadence_ok && contiguous;
    wire timing_fault=!sample_timing_ok || sample_gap;
    // Map each DAC request to the most recent timestamped ADC sample. A page
    // anchor between requests is delivered on the first DAC edge in its epoch.
    wire [63:0] dac_tick=sample_valid ? sample_tick : last_adc_tick;
    wire dac_start=dac_valid_i && (page_start || pending_start);
    always @(posedge radio_clk) begin
        if (!radio_rstn) begin
            requests<=0;
            adc_history<=0;
            last_adc_tick<=0;
        end else begin
            requests<={requests[2:0],dac_valid_i};
            adc_history<={adc_history[2:0],sample_valid};
            if(sample_valid) last_adc_tick<=sample_tick;
        end
        if (sample_valid && page_start) begin pending_anchor<=anchor_tick;pending_first<=first_id_start;end
        if (!radio_rstn || !enable || !rf_owned || timing_fault || dac_valid_i) pending_start<=0;
        else if(page_start) pending_start<=sample_valid;
    end
    localparam integer PHASE_WIDTH=$clog2(2*HALF_SLOT_SAMPLES+625);
    wire [PHASE_WIDTH-1:0] id_phase,null_phase;
    wire id_prev,id_next,id_reset,null_prev,null_bit,null_next,null_busy,null_last;
    wire [63:0] null_tick;
    wire [15:0] mod_i,mod_q;
    assign id_i=id_valid ? mod_i : 0;
    assign id_q=id_valid ? mod_q : 0;
    br_gfsk_iq #(.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES),.STAGE_STEP(1),.TABLE_QUANTIZER(WINDOW_TX),.DEFER_PHASE_COMMIT(WINDOW_TX && TX_PHASE_COMMIT && RADIO_CADENCE!=2),.COMPACT_STEP(WINDOW_TX && RADIO_CADENCE==2)) modulator (
        .clk(radio_clk),.reset_phase(connection_allowed ? !null_busy : id_reset),.valid(id_valid || null_valid),
        .previous_bit(connection_phase ? null_prev : id_prev),.current_bit(connection_phase ? null_bit : id_bit),
        .following_bit(connection_phase ? null_next : id_next),.symbol_phase(connection_phase ? null_phase : id_phase),
        .i_out(mod_i),.q_out(mod_q));
    // Automatic scan closes at connection entry. A page queued before that edge still takes priority.
    assign connection_allowed=AUTO_WINDOW ? radio_rstn && enable && rf_owned && connection_context_ok &&
        connection_tick_ok && sample_timing_ok && !(dac_valid_i && pending_start) : page_connection_allowed;
    wire reply_ready=AUTO_WINDOW ? transport_ready && reply_rf_ready && !missing_sample : page_tx_ready;
    assign diag_ready=reply_ready;
    assign diag_dac_tick=dac_tick;
    br_reply_tx #(.SEALED_DM1_TX(SEALED_DM1_TX),.SLOT_SAMPLES(2*HALF_SLOT_SAMPLES),.STAGE_AHEAD(STAGE_AHEAD),.SPLIT_DEADLINE(WINDOW_TX && SPLIT_NULL_DEADLINE),.PREPARED_JOB(WINDOW_TX && PREPARED_NULL_JOB)) reply (
        .clk(radio_clk),.rst_n(radio_rstn),.cancel(!connection_allowed || reply_abort || (!AUTO_WINDOW && timing_fault)),
        .dm1_enable(reply_dm1),.dh1_enable(reply_dh1),.sealed_dm1(SEALED_DM1_TX==1 && reply_sealed),.acl_payload(reply_payload),
        .request(reply_request && connection_allowed),.sample_valid(dac_valid_i),.sample_tick(dac_tick),
        .slot_tick(poll_slot_tick),.offered_start(offered_null_start),.offered_due(offered_null_due),.poll_tag(poll_slot_tag),.lt_addr(lt_addr),.flags({reply_seqn,reply_arqn,1'b1}),.uap(central_uap),
        .sync_word(sync_word),.tx_ready(reply_ready),.busy(null_busy),.valid(null_valid),.last(null_last),
        .previous_bit(null_prev),.following_bit(null_next),.current_bit(null_bit),.symbol_phase(null_phase),.start_tick(null_tick));
    wire source_valid=id_valid || null_valid;
    wire source_last=id_last || null_last;
    wire [63:0] source_start=connection_phase ? null_tick : id_start_tick;
    assign bb_permit=WINDOW_TX && page_tx_ready;
    assign bb_strobe=WINDOW_TX && source_valid;
    assign bb_tick=dac_tick;
    assign bb_i=mod_i;
    assign bb_q=mod_q;

    wire feed_valid,feed_last;
    wire [15:0] feed_i,feed_q;
    wire [63:0] feed_start;
    generate if(WINDOW_TX) begin : from_window
        reg [WINDOW_PENDING_SAMPLES-1:0] pending,pending_last;
        localparam integer OLD=WINDOW_PENDING_SAMPLES-1;
        reg [63:0] pending_tick[0:OLD],pending_start[0:OLD];
        wire [63:0] expected_tick=pending_tick[OLD],expected_start=pending_start[OLD];
        reg received;
        wire [15:0] received_i,received_q;
        wire matching_sample=converted_valid && pending[OLD] && converted_tick==expected_tick;
        if(TX_PAYLOAD_BANK) begin : banked
            br_tx_payload_bank bank(.clk(radio_clk),.rst_n(radio_rstn),
                .admit(page_tx_ready && !dac_valid_i && matching_sample),
                .offer({converted_i,converted_q}),.payload({received_i,received_q}));
        end else begin : direct_payload
            reg [15:0] data_i,data_q;
            always @(posedge radio_clk) if(page_tx_ready && !dac_valid_i && matching_sample) begin
                data_i<=converted_i;data_q<=converted_q;
            end
            assign {received_i,received_q}={data_i,data_q};
        end
        integer i;
        always @(posedge radio_clk) if(dac_valid_i) begin
            pending_tick[0]<=dac_tick;
            pending_start[0]<=source_start;
            for(i=1;i<WINDOW_PENDING_SAMPLES;i=i+1) begin
                pending_tick[i]<=pending_tick[i-1];
                pending_start[i]<=pending_start[i-1];
            end
        end
        always @(posedge radio_clk) begin
            if(!page_tx_ready) begin
                pending<=0;
                received<=0;
            end else if(dac_valid_i) begin
                pending<={pending[OLD-1:0],source_valid};
                pending_last<={pending_last[OLD-1:0],source_last};
                received<=0;
            end else if(matching_sample) received<=1;
        end
        assign missing_sample=dac_valid_i && pending[OLD] && !received;
        assign feed_valid=pending[OLD] && received;
        assign feed_i=received_i; assign feed_q=received_q;
        assign feed_last=pending_last[OLD]; assign feed_start=expected_start;
    end else begin : direct
        assign missing_sample=1'b0; assign feed_valid=source_valid;
        assign feed_i=mod_i; assign feed_q=mod_q;
        assign feed_last=source_last; assign feed_start=source_start;
    end endgenerate
    // The window pipeline always drains after id_last. A first-ID grant cannot overlap FHS reception.
    // transport_drained requires an idle DAC strobe, so no queued DAC request or missing sample can retire here.
    assign first_id_done=AUTO_WINDOW ? first_id_rf_ready && enable && locked && sample_timing_ok &&
        !first_id_start && transport_drained && waiting_first_drain : page_first_done;
    wire stop_tx=(connection_phase && reply_abort) || !enable || !locked || page_start || timing_fault || missing_sample;
    wire page_issue_ready=SPLIT_PAGE_PERMIT ? transport_ready && page_rf_ready && !stop_tx : page_tx_ready;
    wire page_drained=SPLIT_PAGE_PERMIT ? transport_drained && page_issue_ready : tx_drained;
    br_tx1_output #(.TAIL_SAMPLES(TX_TAIL_SAMPLES>0 ? TX_TAIL_SAMPLES+ADI_PIPE_SAMPLES : 0),.RECEIPT_BANK(WINDOW_TX),.RADIO_CADENCE(RADIO_CADENCE),.SPLIT_TICK_SELECT(AUTO_WINDOW && RADIO_CADENCE==2)) tx1 (
        .clk(radio_clk),.rst_n(radio_rstn),.owned(rf_owned),.page_rf_ready((connection_allowed ? reply_rf_ready : page_rf_ready) && !timing_fault),
        .cancel(stop_tx),.sample_valid(dac_valid_i),.sample_tick(dac_tick),
        .live_tick_selected(sample_valid),.live_tick(sample_tick),.held_tick(last_adc_tick),
        .dac_enable_i(dac_enable_i),.dac_enable_q(dac_enable_q),.dac_valid_i(dac_valid_i),.dac_valid_q(dac_valid_q),
        .legacy_i(legacy_i),.legacy_q(legacy_q),.dac_i(dac_i),.dac_q(dac_q),.word_valid(tx_word_valid),.path_busy(tx_path_busy),.tracking(),.ready(page_tx_ready),.transport_ready(transport_ready),.transport_drained(transport_drained),
        .id_valid(feed_valid),.id_last(feed_last),.id_start_tick(feed_start),.id_i(feed_i),.id_q(feed_q),
        .drained(tx_drained),.drained_tick(drained_tick));
    br_page_id_tx #(.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),.STAGE_AHEAD(STAGE_AHEAD),.PIPELINE_ARM(WINDOW_TX),.CACHE_DAC_EPOCH(AUTO_WINDOW && CACHE_DAC_EPOCH),.STROBE_INDEPENDENT_ARM(RADIO_CADENCE==2)) page_id (
        .adc_valid(sample_valid),.adc_tick(sample_tick),.held_tick(last_adc_tick),
        .clk(radio_clk),.rst_n(radio_rstn),.enable(enable && rf_owned),
        .sample_valid(dac_valid_i),.sample_tick(dac_tick),.sample_gap(timing_fault || (page_start && (!sample_valid || !dac_valid_i))),
        .first_id(page_start ? first_id_start : pending_first),.first_id_done(page_first_done),.waiting_first_drain(waiting_first_drain),
        .anchor_tick(page_start ? anchor_tick : pending_anchor),.fhs_start(dac_start),.locked(locked),.local_dac(local_dac),.page_tx_ready(page_issue_ready),
        .previous_bit(id_prev),.following_bit(id_next),.reset_phase(id_reset),.phase(id_phase),.id_valid(id_valid),.id_bit(id_bit),.id_last(id_last),.id_start_tick(id_start_tick),
        .tx_drained(page_drained),.drained_tick(drained_tick),.connection_allowed(page_connection_allowed),.connection_phase(connection_phase),.connection_tick_ok(connection_tick_ok));
endmodule

module br_tx_payload_bank (
    input wire clk,rst_n,admit,
    input wire [31:0] offer,
    output wire [31:0] payload
);
    reg selected;
    reg [31:0] data0,data1;
    always @(posedge clk) begin
        if(!rst_n) selected<=0;
        else if(admit) selected<=!selected;
        if(selected) data0<=offer;
        else data1<=offer;
    end
    assign payload=selected ? data1 : data0;
endmodule
module br_tx_adc_tick_check #(parameter integer TRUST_TIMEKEEPER=0) (
    input wire clk,rst_n,sample_valid,
    input wire [63:0] sample_tick,
    input wire time_discontinuous,
    output wire contiguous
);
    generate if (TRUST_TIMEKEEPER) begin : source_tick
        assign contiguous=!(sample_valid && time_discontinuous);
    end else begin : own_tick
        reg [63:0] next_adc_tick;
        always @(posedge clk) begin
            if(!rst_n) next_adc_tick<=64'd1;
            else if(sample_valid) next_adc_tick<=sample_tick+64'd1;
        end
        assign contiguous=!(sample_valid && sample_tick!=next_adc_tick);
    end endgenerate
endmodule
`default_nettype wire
