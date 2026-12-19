`timescale 1ns/1ps
`default_nettype none
module br_native_clock #(parameter integer HALF_SLOT_SAMPLES=9600,CLOCKS_PER_SAMPLE=4) (
    input wire clk,rst_n, output reg [27:0] clkn, output wire slot_edge
);
    localparam integer CLOCKS_PER_HALF=CLOCKS_PER_SAMPLE*HALF_SLOT_SAMPLES;
    reg [$clog2(CLOCKS_PER_HALF)-1:0] divider;
    assign slot_edge=clkn[0] && divider==CLOCKS_PER_HALF-1;
    always @(posedge clk) begin
        if(!rst_n) begin divider<=0; clkn<=0; end
        else if(divider==CLOCKS_PER_HALF-1) begin divider<=0; clkn<=clkn+1'b1; end
        else divider<=divider+1'b1;
    end
endmodule

// Vol 2 Part B, page scan and Peripheral page response. Carry the originating
// X/Y1 through the pipeline so a new phase cannot select the previous result.
module br_page_channel(input wire clk, input wire [27:0] address, input wire [4:0] phase,
    input wire reply, output wire [5:0] phase_tag, output reg [6:0] channel,
    output wire [5:0] next_phase_tag, output wire [6:0] next_channel);
    wire [4:0] c={address[8],address[6],address[4],address[2],address[0]};
    wire [6:0] e={address[13],address[11],address[9],address[7],address[5],address[3],address[1]};
    reg [4:0] word0,word1;
    reg [13:0] controls0;
    reg [6:0] controls1;
    reg [7:0] offset0,offset1,sum2;
    reg [6:0] bank3;
    reg [29:0] tags;
    wire [4:0] high_swaps,low_swaps;
    br_perm5 perm(.high_in(word0),.low_in(word1),.controls({controls0[13:7],controls1}),
        .high_swaps(high_swaps),.low_swaps(low_swaps));
    wire [7:0] doubled={bank3,1'b0};
    assign next_channel=doubled>=79 ? doubled-8'd79 : doubled;
    assign next_phase_tag=tags[23:18];
    always @(posedge clk) begin
        tags<={tags[23:0],phase,reply};
        word0<=(phase+address[27:23])^{1'b0,address[22:19]};
        controls0<={c^{5{reply}},address[18:10]}; offset0<={1'b0,e}+{reply,5'b0};
        word1<=high_swaps; controls1<=controls0[6:0]; offset1<=offset0;
        sum2<=offset1+low_swaps;
        bank3<=sum2>=158 ? sum2-8'd158 : sum2>=79 ? sum2-8'd79 : sum2;
        channel<=next_channel;
    end
    assign phase_tag=tags[29:24];
endmodule

module br_page_scan #(parameter integer HALF_SLOT_SAMPLES=9600,GUARD_SAMPLES=0,TX_TAIL_SAMPLES=0,WINDOW_RADIO=0,
    parameter integer CONTIGUOUS_SAMPLE_TICKS=0, PIPELINE_BODY_WINDOW=0, WINDOW_TX_LEAD=5, CLOCKS_PER_SAMPLE=4,
    parameter integer CONFIGURABLE_SCAN=0) (
    input wire clk,rst_n,active,sample_valid,locks_ok,body_time_discontinuous,
    input wire [63:0] sample_tick,
    input wire [27:0] local_address,
    input wire id_seen,first_id_done,body_start,fhs_verified,
    input wire [63:0] id_tick,body_tick,fhs_tick,
    input wire [3:0] parked_ctrl,
    input wire profile_valid,
    input wire [27:0] profile_tag,
    input wire [6:0] profile_channel,
    input wire [2:0] profile_slot,
    output wire reservation_valid,scan_window,scan_epoch_ok,first_request,reply_active,reply_ready,
    output wire fhs_window,fhs_anchor_ok,second_active,second_ready,second_abort,
    output reg [4:0] response_phase,
    output wire [27:0] reservation_tag,
    output wire [6:0] reservation_channel,
    output wire [3:0] ctrl_in,
    output reg [63:0] anchor,
    output reg window_tune,
    output reg [6:0] window_target,
    input wire window_ready,
    input wire [6:0] window_channel,
    output wire next_window_tune,
    output wire [6:0] next_window_target,
    input wire [15:0] scan_interval_slots,scan_window_slots,
    output wire [27:0] native_clock,
    output wire slot_edge, page_due, page_hold,
    output wire [1:0] first_failure
);
    localparam integer SLOT=2*HALF_SLOT_SAMPLES;
    localparam integer ID_SAMPLES=(68*SLOT+624)/625;
    localparam integer REPLY_LIMIT=SLOT+ID_SAMPLES+TX_TAIL_SAMPLES+8;
    localparam integer START_TOL=(10*SLOT+624)/625, RX_LEAD=(14*SLOT+624)/625;
    localparam integer SYNC_END=(85*SLOT+624)/625, BODY_END=(385*SLOT+624)/625;
    // pagerespTO starts at the first acknowledgement, one slot after the page.
    localparam integer PAGE_TIMEOUT=9*SLOT, TW=$clog2(2*(PAGE_TIMEOUT+SLOT)+1);
    localparam integer GW=GUARD_SAMPLES>0 ? $clog2(GUARD_SAMPLES+1) : 1;
    localparam SCAN=2'd0, FIRST_ID=2'd1, WAIT_FHS=2'd2, SECOND_ID=2'd3;
    reg [1:0] state,attempt;
    reg request_pending,was_ready,observed_window,receiving_body;
    reg [15:0] frozen_epoch,observed_epoch;
    reg [TW-1:0] early_tick,body_anchor,body_last,second_anchor;
    reg body_wrap;
    wire scan_due;
    br_native_clock #(.HALF_SLOT_SAMPLES(HALF_SLOT_SAMPLES),.CLOCKS_PER_SAMPLE(CLOCKS_PER_SAMPLE)) timebase(.clk(clk),.rst_n(rst_n),.clkn(native_clock),.slot_edge(slot_edge));
    generate if(CONFIGURABLE_SCAN) begin : activity
        reg started,valid,open;
        reg [15:0] last_slot,last_open,index;
        wire acceptable=scan_window_slots!=0 && scan_window_slots<=scan_interval_slots;
        always @(posedge clk) begin
            if(!rst_n || !active) begin
                started<=0;valid<=0;open<=0;index<=0;
            end else if(!started) begin
                started<=1;valid<=acceptable;
                last_slot<=scan_interval_slots-1'b1;
                last_open<=scan_window_slots-1'b1;
                open<=acceptable && slot_edge;
                index<=slot_edge ? 16'd0 : scan_interval_slots-1'b1;
            end else if(slot_edge && valid) begin
                if(index==last_slot) begin index<=0;open<=1;end
                else begin
                    index<=index+1'b1;
                    if(index==last_open) open<=0;
                end
            end
        end
        assign scan_due=open;
    end else begin : continuous_scan
        assign scan_due=1'b1;
    end endgenerate
    wire [15:0] epoch=state==SCAN ? native_clock[27:12] : frozen_epoch;
    wire [4:0] phase=state==WAIT_FHS || state==SECOND_ID ? response_phase : epoch[4:0];
    wire transmit_phase=state==FIRST_ID || state==SECOND_ID;
    wire [5:0] phase_tag,next_phase_tag;
    wire [6:0] next_channel;
    br_page_channel kernel(.clk(clk),.address(local_address),.phase(phase),.reply(transmit_phase),
        .phase_tag(phase_tag),.channel(reservation_channel),.next_phase_tag(next_phase_tag),.next_channel(next_channel));
    assign reservation_tag={3'b101,state,epoch,phase,2'b00};
    // Match the five registered stages from the phase input to phase_tag and channel.
    reg [4:0] kernel_valid;
    always @(posedge clk) begin
        if(!rst_n) kernel_valid<=0;
        else kernel_valid<={kernel_valid[3:0],1'b1};
    end
    assign reservation_valid=rst_n && active && kernel_valid[4] && phase_tag=={phase,transmit_phase};
    reg selected;
    reg [27:0] selected_tag;
    reg [6:0] selected_channel;
    reg [2:0] selected_slot;
    reg [GW-1:0] guard_count;
    assign ctrl_in=rst_n && active && selected ? {selected_slot,1'b0} : parked_ctrl;
    wire current=selected && selected_tag==reservation_tag && selected_channel==reservation_channel;
    wire [TW-1:0] page_age=sample_tick[TW-1:0]-anchor[TW-1:0];
    wire may_switch=state!=FIRST_ID || page_age>=ID_SAMPLES+(SLOT+624)/625;
    assign next_window_tune=rst_n && active && may_switch && reservation_valid;
    assign next_window_target=(may_switch && reservation_valid) ? reservation_channel : window_target;
    always @(posedge clk) begin
        window_tune<=next_window_tune;
        window_target<=next_window_target;
    end
    wire profile_matches=may_switch && profile_valid && profile_tag==reservation_tag &&
        profile_channel==reservation_channel && profile_slot!=ctrl_in[3:1];
    wire window_matches=window_tune && window_target==reservation_channel &&
        window_ready && window_channel==reservation_channel;
    wire select_new=reservation_valid && !current && (WINDOW_RADIO ? window_matches : profile_matches);
    wire settled=GUARD_SAMPLES>0 && guard_count==GUARD_SAMPLES;
    wire [1:0] loaded_state=selected_tag[24:23];
    wire [15:0] loaded_epoch=selected_tag[22:7];
    wire [4:0] loaded_phase=selected_tag[6:2];
    wire epoch_phase=loaded_phase==loaded_epoch[4:0];
    wire next_matches_slot=next_channel==selected_channel && next_phase_tag=={loaded_phase,loaded_state[0]} &&
        selected_tag[27:25]==3'b101 && selected_tag[1:0]==0;
    // Clock the match with the kernel output. Selecting a different slot clears
    // its guard, so the new slot cannot open a window on the old match.
    reg [3:0] tuned_states;
    always @(posedge clk) begin
        tuned_states<=selected && next_matches_slot ? {loaded_state==SECOND_ID, loaded_state==WAIT_FHS,
            loaded_state==FIRST_ID && epoch_phase, loaded_state==SCAN && epoch_phase} : 4'b0000;
    end
    wire channel_ready=WINDOW_RADIO ? window_ready && window_channel==selected_channel : settled;
    wire guarded_slot=rst_n && active && selected && channel_ready && locks_ok;
    wire capture_id=state==SCAN && observed_window && id_seen && locks_ok;
    wire frozen_slot;
    generate if(WINDOW_RADIO) begin : window_epoch
        reg epoch_match;
        always @(posedge clk) begin
            if(!rst_n || !active) epoch_match<=1'b0;
            else if(capture_id) begin
                // A delayed ID can coincide with selecting the next scan epoch.
                epoch_match<=select_new ? native_clock[27:12]==observed_epoch : loaded_epoch==observed_epoch;
            end else if(select_new) begin
                epoch_match<=state!=SCAN || native_clock[27:12]==frozen_epoch;
            end
        end
        assign frozen_slot=guarded_slot && epoch_match;
    end else begin : narrow_epoch
        assign frozen_slot=guarded_slot && loaded_epoch==frozen_epoch;
    end endgenerate
    wire response_slot=frozen_slot && loaded_phase==response_phase;
    wire fhs_ready=state==WAIT_FHS && tuned_states[WAIT_FHS] && response_slot;
    assign scan_window=scan_due && state==SCAN && tuned_states[SCAN] && guarded_slot && loaded_epoch==native_clock[27:12];
    assign scan_epoch_ok=rst_n && active && state==SCAN && selected && tuned_states[SCAN] && loaded_epoch==native_clock[27:12];
    assign reply_active=rst_n && active && state==FIRST_ID;
    assign reply_ready=reply_active && tuned_states[FIRST_ID] && frozen_slot;
    assign first_request=reply_active && request_pending && sample_valid;
    assign second_active=rst_n && active && state==SECOND_ID;
    assign second_ready=second_active && tuned_states[SECOND_ID] && response_slot;
    wire signed [TW-1:0] sample_offset=sample_tick[TW-1:0]-early_tick;
    wire advance_response=state==WAIT_FHS && !fhs_verified && sample_valid && page_age<PAGE_TIMEOUT &&
        sample_offset>=3*HALF_SLOT_SAMPLES && attempt!=3;
    wire [TW-1:0] next_early_tick=state==SCAN ? id_tick[TW-1:0]+3*HALF_SLOT_SAMPLES : early_tick+4*HALF_SLOT_SAMPLES;
    reg [TW-1:0] early_open,early_close,late_open,late_close;
    reg [TW-1:0] early_anchor_low,early_anchor_high,late_anchor_low,late_anchor_high;
    always @(posedge clk) if(rst_n && active && (capture_id || advance_response)) begin
        early_tick<=next_early_tick;
        early_open<=next_early_tick-RX_LEAD;
        early_close<=next_early_tick+SYNC_END;
        late_open<=next_early_tick+HALF_SLOT_SAMPLES-RX_LEAD;
        late_close<=next_early_tick+HALF_SLOT_SAMPLES+SYNC_END;
        early_anchor_low<=next_early_tick-START_TOL;
        early_anchor_high<=next_early_tick+START_TOL;
        late_anchor_low<=next_early_tick+HALF_SLOT_SAMPLES-START_TOL;
        late_anchor_high<=next_early_tick+HALF_SLOT_SAMPLES+START_TOL;
    end
    function within_window;
        input [TW-1:0] value,first,last;
        begin
            within_window=first<=last ? (value>=first && value<=last) : (value>=first || value<=last);
        end
    endfunction
    wire at_early,at_late;
    generate if(PIPELINE_BODY_WINDOW) begin : staged_sync_windows
        br_body_interval #(.WIDTH(TW),.LENGTH(RX_LEAD+SYNC_END+1)) early_interval (
            .clk(clk),.rst_n(rst_n),.run(active),.restart(capture_id || advance_response),
            .strobe(sample_valid),.time_discontinuous(body_time_discontinuous),
            .tick(sample_tick[TW-1:0]),.anchor(next_early_tick-RX_LEAD),.valid(at_early));
        br_body_interval #(.WIDTH(TW),.LENGTH(RX_LEAD+SYNC_END+1)) late_interval (
            .clk(clk),.rst_n(rst_n),.run(active),.restart(capture_id || advance_response),
            .strobe(sample_valid),.time_discontinuous(body_time_discontinuous),
            .tick(sample_tick[TW-1:0]),.anchor(next_early_tick+HALF_SLOT_SAMPLES-RX_LEAD),.valid(at_late));
    end else begin : timestamp_sync_windows
        assign at_early=within_window(sample_tick[TW-1:0],early_open,early_close);
        assign at_late=within_window(sample_tick[TW-1:0],late_open,late_close);
    end endgenerate
    wire [TW:0] accepted_body_last={1'b0,body_tick[TW-1:0]}+(BODY_END-1);
    wire after_body_start=sample_tick[TW-1:0]>=body_anchor;
    wire before_body_end=sample_tick[TW-1:0]<=body_last;
    wire body_capture=body_start && fhs_window && fhs_anchor_ok;
    wire in_body;
    generate if(PIPELINE_BODY_WINDOW) begin : staged_body_window
        br_body_interval #(.WIDTH(TW),.LENGTH(BODY_END)) interval (
            .clk(clk),.rst_n(rst_n),.run(active && state==WAIT_FHS),.restart(body_capture),
            .strobe(sample_valid),.time_discontinuous(body_time_discontinuous),
            .tick(sample_tick[TW-1:0]),.anchor(body_tick[TW-1:0]),.valid(in_body));
    end else begin : timestamp_body_window
        assign in_body=body_wrap ? (after_body_start || before_body_end) : (after_body_start && before_body_end);
    end endgenerate
    assign fhs_window=fhs_ready && (at_early || at_late || (receiving_body && in_body));
    assign fhs_anchor_ok=within_window(body_tick[TW-1:0],early_anchor_low,early_anchor_high) ||
        within_window(body_tick[TW-1:0],late_anchor_low,late_anchor_high);
    wire lost_lock=was_ready && !locks_ok;
    localparam integer TX_LEAD=WINDOW_RADIO ? WINDOW_TX_LEAD : 3;
    wire first_failed=lost_lock || (sample_valid && (page_age>=REPLY_LIMIT || (page_age>=SLOT-TX_LEAD && !reply_ready)));
    assign first_failure=reply_active && first_failed && !first_id_done ?
        (lost_lock ? 2'd2 : page_age>=REPLY_LIMIT ? 2'd3 : 2'd1) : 2'd0;
    wire second_ready_due,second_reply_due;
    generate if(CONTIGUOUS_SAMPLE_TICKS) begin : counted_second
        reg [TW-1:0] second_elapsed;
        // Keep the state select after the two arithmetic results on 7-series fabric.
        (* keep = "true" *) wire [TW-1:0] verified_elapsed=sample_tick[TW-1:0]-fhs_tick[TW-1:0];
        (* keep = "true" *) wire [TW-1:0] incremented_elapsed=second_elapsed+1'b1;
        always @(posedge clk) begin
            if(state==WAIT_FHS && fhs_verified) second_elapsed<=verified_elapsed;
            else if(state==SECOND_ID && sample_valid) second_elapsed<=incremented_elapsed;
        end
        // FHS is accepted on a strobe. The caller revokes active on a discontinuity.
        // The next valid sample is one tick after the stored age, including at wrap.
        wire next_age_nonzero=!(&second_elapsed);
        assign second_ready_due=next_age_nonzero && second_elapsed>=SLOT-TX_LEAD-1;
        assign second_reply_due=next_age_nonzero && second_elapsed>=REPLY_LIMIT-1;
    end else begin : timestamp_second
        wire [TW-1:0] second_age=sample_tick[TW-1:0]-second_anchor;
        assign second_ready_due=second_age>=SLOT-TX_LEAD;
        assign second_reply_due=second_age>=REPLY_LIMIT;
    end endgenerate
    assign second_abort=second_active && (lost_lock || (sample_valid &&
        (second_reply_due || (second_ready_due && !second_ready))));
    reg sampled_scan_window;
    reg [15:0] sampled_scan_epoch;
    wire detector_window=WINDOW_RADIO ? sampled_scan_window : scan_window;
    assign page_due=rst_n && active && scan_due;
    assign page_hold=rst_n && active && (state!=SCAN || capture_id ||
        (!scan_due && (sampled_scan_window || observed_window)));
    wire [15:0] detector_epoch=WINDOW_RADIO ? sampled_scan_epoch : native_clock[27:12];
    always @(posedge clk) begin
        sampled_scan_window<=scan_window;
        sampled_scan_epoch<=native_clock[27:12];
        observed_window<=rst_n && active && detector_window;
        if(detector_window) observed_epoch<=detector_epoch;
        if(!rst_n || !active) begin selected<=0;guard_count<=0; end
        else if(select_new) begin
            selected<=1;
            selected_tag<=WINDOW_RADIO ? reservation_tag : profile_tag;
            selected_channel<=WINDOW_RADIO ? window_channel : profile_channel;
            selected_slot<=profile_slot;guard_count<=0;
        end else if(!selected || !locks_ok) guard_count<=0;
        else if(sample_valid && !settled && GUARD_SAMPLES>0) guard_count<=guard_count+1'b1;
    end
    always @(posedge clk) begin
        if(!rst_n || !active) begin
            state<=SCAN;request_pending<=0;was_ready<=0;receiving_body<=0;
        end else case(state)
            SCAN: if(capture_id) begin
                state<=FIRST_ID; frozen_epoch<=observed_epoch;anchor<=id_tick;
                response_phase<=observed_epoch[4:0]+5'd1;attempt<=0;
                request_pending<=1;was_ready<=0;
            end
            FIRST_ID: begin
                if(sample_valid) request_pending<=0;
                if(reply_ready) was_ready<=1;
                if(first_id_done || first_failed) begin
                    state<=first_id_done ? WAIT_FHS : SCAN;
                    was_ready<=0;request_pending<=0;receiving_body<=0;
                end
            end
            WAIT_FHS: begin
                if(body_capture) begin
                    body_anchor<=body_tick[TW-1:0];
                    {body_wrap,body_last}<=accepted_body_last;
                    receiving_body<=1;
                end else if(!fhs_ready || !in_body) receiving_body<=0;
                if(fhs_verified) begin
                    state<=SECOND_ID;second_anchor<=fhs_tick[TW-1:0];was_ready<=0;receiving_body<=0;
                end else if(sample_valid && page_age>=PAGE_TIMEOUT) begin
                    state<=SCAN;receiving_body<=0;
                end else if(advance_response) begin
                    attempt<=attempt+1'b1;response_phase<=response_phase+1'b1;receiving_body<=0;
                end
            end
            SECOND_ID: begin
                if(second_ready) was_ready<=1;
                if(second_abort) begin state<=SCAN;was_ready<=0;end
            end
        endcase
    end
endmodule

module br_body_interval #(parameter integer WIDTH=19, LENGTH=11828) (
    input wire clk, rst_n, run, restart, strobe, time_discontinuous,
    input wire [WIDTH-1:0] tick, anchor,
    output wire valid
);
    reg inside_window;
    reg [WIDTH-1:0] open_before,close_before;
    wire [WIDTH-1:0] tick_after_edge=tick+strobe;
    wire [WIDTH-1:0] initial_age=tick_after_edge-anchor;
    always @(posedge clk) begin
        if(!rst_n || !run || time_discontinuous) inside_window<=0;
        else if(restart) begin
            open_before<=anchor-1'b1;
            close_before<=anchor+(LENGTH-1);
            inside_window<=initial_age<LENGTH;
        end else if(strobe) begin
            if(tick==close_before) inside_window<=0;
            else if(tick==open_before) inside_window<=1;
        end
    end
    assign valid=inside_window && rst_n && run && !time_discontinuous;
endmodule
`default_nettype wire
