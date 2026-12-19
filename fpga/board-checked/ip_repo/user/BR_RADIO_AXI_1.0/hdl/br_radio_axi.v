`timescale 1ns/1ps
`default_nettype none
module br_radio_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 12,
    parameter integer WATCHDOG_CYCLES = 100000000,
    parameter integer WINDOW_RADIO = 0,
    parameter integer ALIGN_DIAG = 0,
    parameter integer NULL_DIAG_BUILD = 0,
    parameter integer ARQ_DIAG = 0,
    parameter integer ID1_DIAG = 0,
    parameter integer SLOT_DIAG = 0,
    parameter integer POLL_DIAG = 0,
    parameter integer HISTORY_DIAG = 0,
    parameter integer SEQN_DIAG = 0,
    parameter integer SEALED_DM1_TX = 0,
    parameter integer SEALED_DM1_RX = 0,
    parameter integer STOP_VERDICT = 0,
    parameter integer RESUME_RX = 0,
    parameter integer RESUME_TX = 0
) (
    input wire s_axi_aclk, input wire s_axi_aresetn,
    input wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
    input wire [2:0] s_axi_awprot, input wire s_axi_awvalid,
    output wire s_axi_awready,
    input wire [C_S_AXI_DATA_WIDTH-1:0] s_axi_wdata,
    input wire [(C_S_AXI_DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input wire s_axi_wvalid, output wire s_axi_wready,
    output reg [1:0] s_axi_bresp, output reg s_axi_bvalid,
    input wire s_axi_bready,
    input wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_araddr,
    input wire [2:0] s_axi_arprot, input wire s_axi_arvalid,
    output wire s_axi_arready,
    output reg [C_S_AXI_DATA_WIDTH-1:0] s_axi_rdata,
    output reg [1:0] s_axi_rresp, output reg s_axi_rvalid,
    input wire s_axi_rready,
    input wire radio_clk, radio_rstn,
    input wire page_verified, poll_verified, sync_updated, sync_expired, sync_recovered, rx_afh_verified,
    input wire [18:0] page_diag,
    input wire [7:0] align_diag, null_diag,
    input wire [255:0] track_stats,
    input wire [95:0] arq_stats,
    input wire [76:0] page_fields,
    input wire [63:0] packet_tick,
    input wire [27:0] poll_slot_tag,
    input wire [6:0] poll_channel,
    input wire iq_transport_idle, rx_lock_pin, tx_lock_pin,
    input wire dm1_live, dm1_valid, dm1_seqn,
    input wire [143:0] dm1_data,
    output wire dm1_take,
    output wire worker_rf_ready, worker_ctrl_ready,
    output wire [31:0] issued_id, output wire issued_valid,
    output wire br_tx_gate, br_mode, br_radio_enable, diag_permit, diag_active,
    output wire tx_dm1_valid,
    output wire [143:0] tx_dm1_data,
    input wire [80:0] acl_rx_ext,
    output wire [80:0] acl_tx_ext,
    input wire tx_dm1_ready,tx_dm1_acked,
    input wire tx_dm1_rejected,tx_sealed_abort,tx_sealed_capable,
    output wire tx_resume,
    output wire [4:0] tx_sealed_meta,
    output wire [31:0] page_scan_activity,
    input wire [23:0] page_cod,
    output wire [23:0] local_cod,
    output wire [15:0] inquiry_seed,
    output wire [1:0] scan_mode,
    output wire [31:0] inquiry_scan_activity,
    input wire [31:0] id1_diag,
    input wire [31:0] slot_diag,
    input wire [15:0] poll_diag,
    input wire history_active,
    input wire [31:0] history_diag,
    input wire [4:0] sequence_state,
    input wire resume_capable,rx_sealed_capable,rx_sealed_offer,rx_sealed_seqn,
    input wire rx_sealed_retire,rx_sealed_commit,rx_sealed_abort,rx_sealed_failed,
    input wire [31:0] rx_sealed_ticket,
    input wire [175:0] rx_sealed_data,
    output wire [31:0] rx_sealed_epoch,rx_verdict_ticket,
    input wire rx_resume_offer,
    output wire [1:0] rx_stop_auth,
    output wire rx_sealed_ready,rx_verdict_valid,rx_mic_ok
);
    reg [31:0] control, task_id, event_count;
    reg [31:0] tick;
    reg address_pending, data_pending, write_aligned;
    reg [C_S_AXI_ADDR_WIDTH-3:0] write_register;
    reg [31:0] write_data;
    reg [3:0] write_strobe;
    wire [31:0] write_mask = {{8{write_strobe[3]}}, {8{write_strobe[2]}},
                              {8{write_strobe[1]}}, {8{write_strobe[0]}}};
    wire [31:0] control_data = {write_data[31:1], write_data[0] && !write_data[1]};
    assign s_axi_awready = s_axi_aresetn && !address_pending && !s_axi_bvalid;
    assign s_axi_wready  = s_axi_aresetn && !data_pending && !s_axi_bvalid;
    assign s_axi_arready = s_axi_aresetn && !s_axi_rvalid;
    assign br_tx_gate = WINDOW_RADIO ? br_radio_enable : control[0] && !control[1];
    wire write_valid = address_pending && data_pending;
    wire full_write = write_valid && &write_strobe;
    wire task_start = full_write && write_register==6 && write_data==1;
    wire task_stop = write_valid && write_register==0 && write_strobe[0] && write_data[1];
    wire task_renew = full_write && write_register==7;
    wire task_ready, radio_active, task_expired;
    assign diag_active = radio_active;
    wire [31:0] radio_task_id;
    localparam HAS_WINDOWS = WINDOW_RADIO != 0 && C_S_AXI_ADDR_WIDTH >= 7;
    localparam HAS_ALIGN_DIAG = HAS_WINDOWS && ALIGN_DIAG != 0;
    localparam HAS_NULL_DIAG = HAS_WINDOWS && NULL_DIAG_BUILD != 0;
    localparam HAS_PEER_COD = HAS_NULL_DIAG && C_S_AXI_ADDR_WIDTH >= 8 && NULL_DIAG_BUILD == 32'h26121208;
    localparam HAS_ARQ_DIAG = HAS_PEER_COD && ARQ_DIAG == 1;
    localparam HAS_ID1_DIAG = HAS_ARQ_DIAG && C_S_AXI_ADDR_WIDTH >= 9 && ID1_DIAG == 1;
    localparam HAS_SLOT_DIAG = HAS_ID1_DIAG && SLOT_DIAG == 1;
    localparam HAS_POLL_DIAG = HAS_SLOT_DIAG && POLL_DIAG == 1;
    localparam HAS_HISTORY_DIAG = HAS_POLL_DIAG && HISTORY_DIAG == 1;
    localparam HAS_SEQN = HAS_ARQ_DIAG && C_S_AXI_ADDR_WIDTH >= 9 && SEQN_DIAG == 1;
    localparam HAS_SEALED = HAS_SEQN && SEALED_DM1_TX == 1;
    wire sealed_cap;
    assign sealed_cap=HAS_SEALED && tx_sealed_capable;
    localparam HAS_SEALED_RX = HAS_SEALED && SEALED_DM1_RX == 1;
    localparam HAS_RESUME_TX = HAS_SEALED_RX && STOP_VERDICT==1 && RESUME_RX==1 && RESUME_TX==1;
    wire rx_cap;
    assign rx_cap=HAS_SEALED_RX && sealed_cap && rx_sealed_capable;
    localparam HAS_SCAN = HAS_PEER_COD || (HAS_NULL_DIAG && C_S_AXI_ADDR_WIDTH >= 8 && NULL_DIAG_BUILD == 32'h26121207);
    localparam HAS_ACL = HAS_SCAN || (HAS_NULL_DIAG && C_S_AXI_ADDR_WIDTH >= 8 && NULL_DIAG_BUILD == 32'h26121206);
    localparam HAS_DM1_TX = HAS_NULL_DIAG && C_S_AXI_ADDR_WIDTH >= 8 && NULL_DIAG_BUILD == 32'h26121205;
    localparam HAS_DM1 = HAS_DM1_TX || (HAS_NULL_DIAG && C_S_AXI_ADDR_WIDTH >= 8 && NULL_DIAG_BUILD == 32'h26121204);
    localparam HAS_TRACK_STATS = HAS_NULL_DIAG && (NULL_DIAG_BUILD == 32'h26121202 || HAS_DM1 || HAS_ACL);
    wire start_allowed, window_stop;
    wire [31:0] window_status;
    wire guard_ready,scan_synced;
    wire [31:0] scan_value;
    wire [2:0] scan_status;
    wire cod_synced;
    wire [31:0] cod_value;
    wire [2:0] cod_status;
    wire seed_synced;
    wire [31:0] seed_value;
    wire [2:0] seed_status;
    wire control_synced,scan_enabled;
    wire [31:0] scan_control;
    wire cfg_axi_ready,cfg_radio_ready,acl_axi_ready,acl_radio_ready;
    assign worker_rf_ready=cfg_radio_ready;
    assign worker_ctrl_ready=cfg_axi_ready;
    br_reset_hub resets(.axi_clk(s_axi_aclk),.radio_clk(radio_clk),.axi_rstn(s_axi_aresetn),.radio_rstn(radio_rstn),
        .grant(br_mode),.axi_ready(cfg_axi_ready),.radio_ready(cfg_radio_ready),
        .axi_released(acl_axi_ready),.radio_released(acl_radio_ready));
    wire [2:0] control_status;
    assign task_ready = guard_ready && scan_synced && cod_synced && seed_synced && control_synced;
    generate if(HAS_PEER_COD) begin : inquiry_control_interface
        wire [31:0] published_control;
        wire seed_ready=seed_synced && (|seed_value[15:0]);
        br_scan_cdc #(.INQUIRY(1)) mailbox_control(
            .axi_clk(s_axi_aclk),.axi_ready(cfg_axi_ready),.radio_clk(radio_clk),.radio_ready(cfg_radio_ready),
            .idle(guard_ready && !window_status[0] && iq_transport_idle),.write(write_valid && write_register==49),
            .full(full_write && write_aligned && (!write_data[26] || seed_ready)),.value(write_data),
            .held(scan_control),.synced(control_synced),.status(control_status),.published(published_control));
        assign scan_enabled=|scan_control[27:26];
        assign scan_mode=published_control[27:26];
        assign inquiry_scan_activity={3'd0,published_control[25:13],3'd0,published_control[12:0]};
    end else begin : no_inquiry_control_interface
        assign control_synced=1'b1;
        assign scan_enabled=1'b1;
        assign scan_mode=2'd2;
        assign {scan_control,control_status,inquiry_scan_activity}=67'd0;
    end endgenerate
    generate if(HAS_PEER_COD) begin : inquiry_seed_interface
        wire [31:0] published_seed;
        br_scan_cdc #(.ONCE_SEED(1)) mailbox_seed(
            .axi_clk(s_axi_aclk),.axi_ready(cfg_axi_ready),.radio_clk(radio_clk),.radio_ready(cfg_radio_ready),
            .idle(guard_ready && !window_status[0] && iq_transport_idle),.write(write_valid && write_register==31),
            .full(full_write && write_aligned),.value(write_data),.held(seed_value),
            .synced(seed_synced),.status(seed_status),.published(published_seed));
        assign inquiry_seed=published_seed[15:0];
    end else begin : no_inquiry_seed_interface
        assign seed_synced=1'b1;
        assign {seed_value,seed_status,inquiry_seed}=51'd0;
    end endgenerate
    generate if(HAS_PEER_COD) begin : local_cod_interface
        wire [31:0] published_cod;
        br_scan_cdc #(.LOCAL_COD(1)) mailbox_cod(
            .axi_clk(s_axi_aclk),.axi_ready(cfg_axi_ready),.radio_clk(radio_clk),.radio_ready(cfg_radio_ready),
            .idle(guard_ready && !window_status[0] && iq_transport_idle),.write(write_valid && write_register==62),
            .full(full_write && write_aligned),.value(write_data),.held(cod_value),
            .synced(cod_synced),.status(cod_status),.published(published_cod));
        assign local_cod=published_cod[23:0];
    end else begin : no_local_cod_interface
        assign cod_synced=1'b1;
        assign {cod_value,cod_status,local_cod}=59'd0;
    end endgenerate
    generate if(HAS_SCAN) begin : scan_interface
        br_scan_cdc mailbox_scan(
            .axi_clk(s_axi_aclk),.axi_ready(cfg_axi_ready),.radio_clk(radio_clk),.radio_ready(cfg_radio_ready),
            .idle(guard_ready && !window_status[0]),.write(write_valid && write_register==60),
            .full(full_write && write_aligned),.value(write_data),.held(scan_value),
            .synced(scan_synced),.status(scan_status),.published(page_scan_activity));
    end else begin : no_scan_interface
        assign scan_synced=1'b1;
        assign {scan_value,scan_status,page_scan_activity}=67'd0;
    end endgenerate
    wire start_accepted = task_start && task_ready && start_allowed;
    generate if (HAS_WINDOWS) begin : windows
        (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] rx_lock_sync, tx_lock_sync;
        always @(posedge s_axi_aclk) begin
            if (!cfg_axi_ready) begin rx_lock_sync <= 0; tx_lock_sync <= 0; end
            else begin
                rx_lock_sync <= {rx_lock_sync[0],rx_lock_pin};
                tx_lock_sync <= {tx_lock_sync[0],tx_lock_pin};
            end
        end
        reg armed, transport_conflict;
        wire window_write = full_write && write_register == 18;
        wire disarm = window_write && write_data == 0;
        wire prerequisites = iq_transport_idle && rx_lock_sync[1] && tx_lock_sync[1];
        assign start_allowed = cfg_axi_ready && armed && prerequisites;
        assign window_stop = !cfg_axi_ready || !iq_transport_idle || disarm;
        assign window_status = {27'd0,transport_conflict,tx_lock_sync[1],rx_lock_sync[1],iq_transport_idle,armed};
        // An arm covers one START. A later retune may drop PLL lock during the lease.
        always @(posedge s_axi_aclk) begin
            if (!cfg_axi_ready) begin armed <= 0; transport_conflict <= 0; end
            else begin
                if (!iq_transport_idle && (armed || br_mode)) transport_conflict <= 1;
                if (!prerequisites || task_stop || disarm || start_accepted) armed <= 0;
                else if (window_write && write_data == 1 && task_ready && scan_enabled) begin
                    armed <= 1;
                    transport_conflict <= 0;
                end
            end
        end
    end else begin : no_window_regs
        assign start_allowed = WINDOW_RADIO == 0;
        assign window_stop = 1'b0;
        assign window_status = 32'd0;
    end endgenerate
    br_task_guard #(.WATCHDOG_CYCLES(WATCHDOG_CYCLES),.ASYNC_REVOKE(WINDOW_RADIO)) guard (
        .axi_clk(s_axi_aclk), .axi_rstn(s_axi_aresetn), .start(start_accepted), .stop(task_stop || window_stop),
        .renew(task_renew), .token(write_data), .radio_clk(radio_clk), .radio_rstn(radio_rstn),
        .radio_released(acl_radio_ready), .axi_grant(br_mode), .radio_enable(br_radio_enable), .task_id(radio_task_id),
        .radio_id(issued_id), .radio_id_valid(issued_valid),
        .diag_permit(diag_permit), .ready(guard_ready), .radio_active(radio_active), .expired(task_expired));
    wire [31:0] dm1_ticket,dm1_epoch,dm1_completed;
    wire [143:0] dm1_payload;
    wire dm1_sequence,dm1_linked;
    wire [31:0] acl_radio_epoch;
    wire [223:0] acl_payload;
    wire acl_dh1;
    generate if (HAS_ACL) begin : acl_interface
        assign dm1_payload = 144'd0;
        br_acl_cdc mailbox_rx (
            .radio_clk(radio_clk), .radio_released(acl_radio_ready), .axi_clk(s_axi_aclk), .axi_rstn(s_axi_aresetn),
            .axi_released(acl_axi_ready), .live(dm1_live), .head_valid(dm1_valid), .head_seqn(dm1_seqn),
            .head_dh1(acl_rx_ext[80]), .head_data({acl_rx_ext[79:0],dm1_data}), .take(dm1_take),
            .consume(full_write && write_aligned && write_register==32), .token(write_data),
            .valid(), .out_seqn(dm1_sequence), .out_dh1(acl_dh1), .out_data(acl_payload), .ticket(dm1_ticket),
            .epoch(dm1_epoch), .completed(dm1_completed), .linked(dm1_linked), .radio_epoch(acl_radio_epoch));
    end else if (HAS_DM1) begin : dm1_interface
        assign {acl_dh1,acl_payload} = 225'd0;
        br_dm1_cdc mailbox_rx (
            .radio_clk(radio_clk), .radio_rstn(radio_rstn), .axi_clk(s_axi_aclk), .axi_rstn(s_axi_aresetn),
            .grant(br_mode), .live(dm1_live), .head_valid(dm1_valid), .head_seqn(dm1_seqn), .head_data(dm1_data), .take(dm1_take),
            .consume(full_write && write_aligned && write_register==32), .token(write_data),
            .valid(), .out_seqn(dm1_sequence), .out_data(dm1_payload), .ticket(dm1_ticket),
            .epoch(dm1_epoch), .completed(dm1_completed), .linked(dm1_linked));
    end else begin : no_dm1_interface
        assign {acl_dh1,acl_payload} = 225'd0;
        assign dm1_linked = 1'b0;
        assign dm1_take = 1'b0;
        assign dm1_epoch = 32'd0;
        assign dm1_completed = 32'd0;
        assign dm1_ticket = 32'd0;
        assign dm1_payload = 144'd0;
        assign dm1_sequence = 1'b0;
    end endgenerate
    wire [8:0] rx_status;
    wire [31:0] rx_token;
    wire [175:0] rx_record;
    generate if(!HAS_ACL) begin : no_acl_epoch
        assign acl_radio_epoch=0;
    end endgenerate
    generate if(HAS_SEALED_RX) begin : sealed_rx_interface
        localparam HAS_RESUME=STOP_VERDICT==1 && RESUME_RX==1;
        wire resume_present;
        wire command;
        assign command=write_valid && write_register>=98 && write_register<=(HAS_RESUME ? 103 : STOP_VERDICT==1 ? 102 : 100);
        wire [2:0] action=write_register==98 ? 3'd1 : write_register==99 ? 3'd2 :
                          write_register==100 ? 3'd3 : write_register==101 ? 3'd4 : write_register==102 ? 3'd5 : 3'd6;
        wire accepted,busy,present,sent,seqn;
        wire [1:0] outcome;
        reg invalid,failed_radio;
        (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] failed_sync;
        always @(posedge radio_clk)
            failed_radio<=radio_rstn && dm1_linked && rx_sealed_failed;
        always @(posedge s_axi_aclk) begin
            if(!s_axi_aresetn || !rx_cap || !dm1_epoch) begin
                failed_sync<=0;invalid<=0;
            end else begin
                failed_sync<={failed_sync[0],failed_radio};
                if(command) invalid<=!accepted;
            end
        end
        assign rx_sealed_epoch=rx_cap ? acl_radio_epoch : 0;
        assign rx_status=rx_cap && |dm1_epoch ? {resume_present,invalid,failed_sync[1],seqn,outcome,busy,sent,present} : 0;
        br_sealed_rx_cdc #(.RESUME_RX(RESUME_RX),.STOP_VERDICT(STOP_VERDICT)) mailbox(
            .resume_offer(rx_resume_offer),.out_resume(resume_present),
            .stop_auth(rx_stop_auth),
            .radio_clk(radio_clk),.axi_ready(cfg_axi_ready),.axi_clk(s_axi_aclk),
            .grant(br_mode && rx_cap),.linked(dm1_linked),.radio_epoch(rx_sealed_epoch),.epoch(dm1_epoch),
            .offer(rx_sealed_offer),.seqn(rx_sealed_seqn),.ticket(rx_sealed_ticket),.data(rx_sealed_data),
            .ready(rx_sealed_ready),.verdict_valid(rx_verdict_valid),.verdict_ticket(rx_verdict_ticket),.mic_ok(rx_mic_ok),
            .retire(rx_sealed_retire),.commit(rx_sealed_commit),.aborted(rx_sealed_abort),
            .write(command && full_write && write_aligned),.token(write_data),.action(action),
            .command_ok(accepted),.command_busy(busy),.present(present),.sent(sent),.out_seqn(seqn),
            .outcome(outcome),.out_ticket(rx_token),.out_data(rx_record));
    end else begin : no_sealed_rx_interface
        assign rx_sealed_epoch=0;
        assign rx_verdict_ticket=0;
        assign rx_stop_auth=2'd0;
        assign {rx_sealed_ready,rx_verdict_valid,rx_mic_ok}=3'd0;
        assign rx_status=0;
        assign rx_token=0;
        assign rx_record=0;
    end endgenerate
    wire [2:0] tx_status;
    wire [31:0] tx_ticket,tx_completed;
    wire [4:0] sealed_status;
    wire [31:0] sealed_ticket,sealed_completed,sealed_rejected,sealed_aborted;
    wire sealed_write=sealed_cap && write_register>=80 && write_register<=88;
    wire [5:0] tx_index=sealed_write ? write_register-80+51 : write_register;
    generate if(!HAS_ACL) begin : no_sealed_interface
        assign tx_resume=0;
        assign {tx_sealed_meta,sealed_status}=10'd0;
        assign {sealed_ticket,sealed_completed,sealed_rejected,sealed_aborted}=128'd0;
    end endgenerate
    generate if(HAS_ACL) begin : acl_tx_interface
        br_acl_tx_cdc #(.SEALED_DM1_TX(HAS_SEALED),.RESUME_TX(HAS_RESUME_TX)) mailbox_tx(
            .tx_resume(tx_resume),
            .sealed_write(sealed_write),.sealed_status(sealed_status),.sealed_ticket(sealed_ticket),
            .sealed_completed(sealed_completed),.sealed_rejected(sealed_rejected),.sealed_aborted(sealed_aborted),
            .tx_meta(tx_sealed_meta),.tx_rejected(tx_dm1_rejected),.tx_abort(tx_sealed_abort),
            .axi_clk(s_axi_aclk),.axi_rstn(s_axi_aresetn),.radio_clk(radio_clk),.radio_released(acl_radio_ready),
            .axi_released(acl_axi_ready),.linked(dm1_linked),.epoch(dm1_epoch),
            .write(write_valid && (sealed_write || (write_register>=51 && write_register<=59))),.full(full_write && write_aligned),
            .index(tx_index),.value(write_data),.status(tx_status),.ticket(tx_ticket),.completed(tx_completed),
            .tx_valid(tx_dm1_valid),.tx_dh1(acl_tx_ext[80]),.tx_data({acl_tx_ext[79:0],tx_dm1_data}),
            .tx_ready(tx_dm1_ready),.tx_acked(tx_dm1_acked));
    end else if(HAS_DM1_TX) begin : tx_interface
        assign acl_tx_ext=81'd0;
        br_dm1_tx_cdc mailbox_tx(
            .axi_clk(s_axi_aclk),.axi_rstn(s_axi_aresetn),.radio_clk(radio_clk),.radio_rstn(radio_rstn),
            .grant(br_mode),.linked(dm1_linked),.epoch(dm1_epoch),
            .write(write_valid && write_register>=45 && write_register<=50),.full(full_write && write_aligned),
            .index(write_register[5:0]),.value(write_data),.status(tx_status),.ticket(tx_ticket),.completed(tx_completed),
            .tx_valid(tx_dm1_valid),.tx_data(tx_dm1_data),.tx_ready(tx_dm1_ready),.tx_acked(tx_dm1_acked));
    end else begin : no_tx_interface
        assign acl_tx_ext=81'd0;
        assign {tx_status,tx_ticket,tx_completed,tx_dm1_valid,tx_dm1_data}=212'd0;
    end endgenerate
    wire link_busy, link_valid, link_eligible;
    wire [32:0] link_flags;
    wire [7:0] link_null_flags;
    wire [255:0] link_track;
    wire [95:0] link_arq;
    wire [31:0] link_id1,link_slot,link_history;
    wire [15:0] link_poll;
    wire link_request = full_write && write_register==8 && write_data==1;
    wire [76:0] link_fields;
    wire [23:0] link_cod;
    wire [63:0] link_stamp;
    wire [27:0] link_tag;
    wire [6:0] link_channel;
    wire [31:0] link_task;
    wire have_fhs = link_valid && link_flags[0];
    wire have_poll_diag = HAS_POLL_DIAG && have_fhs && link_eligible && !link_busy &&
                          !start_accepted && !link_request && link_task==radio_task_id;
    wire have_track = HAS_TRACK_STATS && have_fhs && link_track[249];
    wire have_poll = link_valid && link_flags[1];
    wire have_arq = HAS_ARQ_DIAG && have_track && have_poll;
    wire [4:0] link_sequence;
    reg [31:0] sequence_epoch;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn || !br_mode || !radio_active || start_accepted || !dm1_epoch)
            sequence_epoch <= 0;
        else if (link_request && link_eligible && !link_busy)
            sequence_epoch <= dm1_epoch;
    end
    wire have_sequence;
    assign have_sequence = HAS_SEQN && have_arq && link_eligible && !link_busy && !link_request &&
                         !start_accepted && !task_stop && br_mode && radio_active && link_task==radio_task_id &&
                         |sequence_epoch && sequence_epoch==dm1_epoch;
    br_link_snapshot link_snapshot (
        .axi_clk(s_axi_aclk), .axi_ready(cfg_axi_ready), .radio_clk(radio_clk), .radio_ready(cfg_radio_ready),
        .start_accepted(start_accepted), .task_id(radio_task_id),
        .radio_active(radio_active), .radio_enable(br_radio_enable),
        .request(link_request),
        .page_diag(HAS_WINDOWS ? page_diag : 19'd0), .align_diag(HAS_ALIGN_DIAG ? align_diag : 8'd0),
        .null_diag(HAS_NULL_DIAG ? null_diag : 8'd0), .null_flags(link_null_flags),
        .track_stats(HAS_TRACK_STATS ? track_stats : 256'd0), .track_snapshot(link_track),
        .sequence_state(HAS_SEQN && dm1_linked ? sequence_state : 5'd0), .sequence_snapshot(link_sequence),
        .history_active(HAS_HISTORY_DIAG && history_active),
        .history_diag(HAS_HISTORY_DIAG ? history_diag : 32'd0), .history_snapshot(link_history),
        .poll_diag(HAS_POLL_DIAG ? poll_diag : 16'd0), .poll_snapshot(link_poll),
        .slot_diag(HAS_SLOT_DIAG ? slot_diag : 32'd0), .slot_snapshot(link_slot),
        .id1_diag(HAS_ID1_DIAG ? id1_diag : 32'd0), .id1_snapshot(link_id1),
        .arq_stats(HAS_ARQ_DIAG ? arq_stats : 96'd0), .arq_snapshot(link_arq),
        .page_cod(HAS_PEER_COD ? page_cod : 24'd0), .cod(link_cod),
        .page_fields(page_fields), .packet_tick(packet_tick), .page_verified(page_verified),
        .poll_verified(poll_verified), .poll_slot_tag(poll_slot_tag), .poll_channel(poll_channel),
        .sync_updated(sync_updated), .sync_expired(sync_expired), .sync_recovered(sync_recovered), .rx_afh_verified(rx_afh_verified),
        .busy(link_busy), .valid(link_valid), .eligible(link_eligible), .record_task(link_task),
        .flags(link_flags), .fields(link_fields), .stamp(link_stamp), .tag(link_tag), .channel(link_channel));
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            address_pending <= 0; data_pending <= 0;
            control <= 0; task_id <= 0; event_count <= 0; tick <= 0;
            s_axi_bvalid <= 0; s_axi_bresp <= 0; s_axi_rvalid <= 0;
            s_axi_rresp <= 0; s_axi_rdata <= 0;
        end else begin
            tick <= tick + 1;
            if (s_axi_awvalid && s_axi_awready) begin
                write_register <= s_axi_awaddr[C_S_AXI_ADDR_WIDTH-1:2];
                write_aligned <= s_axi_awaddr[1:0]==0;
                address_pending <= 1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                write_data <= s_axi_wdata;
                write_strobe <= s_axi_wstrb;
                data_pending <= 1;
            end
            if (write_valid) begin
                address_pending <= 0; data_pending <= 0;
                s_axi_bvalid <= 1; s_axi_bresp <= 0;
                case (write_register)
                    0: begin
                        control <= (control & ~write_mask) | (control_data & write_mask);
                        if (write_strobe[0] && write_data[2]) task_id <= task_id + 1'b1;
                    end
                    2: task_id <= (task_id & ~write_mask) | (write_data & write_mask);
                    default: begin end
                endcase
            end else if (s_axi_bready) s_axi_bvalid <= 0;
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1; s_axi_rresp <= 0;
                case (s_axi_araddr[C_S_AXI_ADDR_WIDTH-1:2])
                    0: s_axi_rdata <= control;
                    1: s_axi_rdata <= {30'd0, control[1:0]};
                    2: s_axi_rdata <= task_id;
                    3: s_axi_rdata <= tick;
                    4: s_axi_rdata <= event_count;
                    5: s_axi_rdata <= 32'h42523031;
                    6: s_axi_rdata <= {1'b1, (C_S_AXI_ADDR_WIDTH >= 7), (HAS_WINDOWS != 0), 25'd0, task_expired, radio_active, br_mode, task_ready};
                    7: s_axi_rdata <= radio_task_id;
                    8: s_axi_rdata <= {29'd0,link_eligible,link_valid,link_busy};
                    9: s_axi_rdata <= link_valid ? link_task : 0;
                    10: s_axi_rdata <= link_valid ? {{3{(HAS_WINDOWS != 0)}},(HAS_ALIGN_DIAG != 0),3'd0,link_flags[24:0]} : 0;
                    11: s_axi_rdata <= have_fhs ? link_fields[31:0] : 0;
                    12: s_axi_rdata <= have_fhs ? {13'd0,link_fields[50:32]} : 0;
                    13: s_axi_rdata <= have_fhs ? {6'd0,link_fields[76:51]} : 0;
                    14: s_axi_rdata <= have_fhs ? link_stamp[31:0] : 0;
                    15: s_axi_rdata <= have_fhs ? link_stamp[63:32] : 0;
                    16: s_axi_rdata <= have_poll ? {4'd0,link_tag} : 0;
                    17: s_axi_rdata <= have_poll ? {25'd0,link_channel} : 0;
                    18: s_axi_rdata <= window_status;
                    19: s_axi_rdata <= link_valid && HAS_ALIGN_DIAG ? {24'd0,link_flags[32:25]} : 0;
                    20: s_axi_rdata <= HAS_NULL_DIAG ? {16'h4e01,7'd0,link_valid,have_poll ? link_null_flags : 8'd0} : 0;
                    21: s_axi_rdata <= HAS_NULL_DIAG ? NULL_DIAG_BUILD : 0;
                    22: s_axi_rdata <= have_track ? link_track[31:0] : 0;
                    23: s_axi_rdata <= have_track ? link_track[63:32] : 0;
                    24: s_axi_rdata <= have_track ? link_track[95:64] : 0;
                    25: s_axi_rdata <= have_track ? link_track[127:96] : 0;
                    26: s_axi_rdata <= have_track ? link_track[159:128] : 0;
                    27: s_axi_rdata <= have_track ? link_track[191:160] : 0;
                    28: s_axi_rdata <= have_track ? link_track[223:192] : 0;
                    29: s_axi_rdata <= have_track ? {3'd0,link_track[252:224]} : 0;
                    30: s_axi_rdata <= HAS_PEER_COD && have_fhs ? {1'b1,7'd0,link_cod} : 0;
                    31: s_axi_rdata <= {13'd0,seed_status,seed_value[15:0]};
                    32: s_axi_rdata <= dm1_ticket;
                    33: s_axi_rdata <= dm1_payload[31:0];
                    34: s_axi_rdata <= dm1_payload[63:32];
                    35: s_axi_rdata <= dm1_payload[95:64];
                    36: s_axi_rdata <= dm1_payload[127:96];
                    37: s_axi_rdata <= {15'd0,HAS_DM1 && dm1_sequence,dm1_payload[143:128]};
                    38: s_axi_rdata <= HAS_ACL ? 32'h41520101 : HAS_DM1 ? 32'h444d0102 : 0;
                    39: s_axi_rdata <= dm1_epoch;
                    40: s_axi_rdata <= dm1_completed;
                    41: s_axi_rdata <= HAS_ACL ? 32'h41540101 : HAS_DM1_TX ? 32'h44540101 : 0;
                    42: s_axi_rdata <= {29'd0,tx_status};
                    43: s_axi_rdata <= tx_ticket;
                    44: s_axi_rdata <= tx_completed;
                    45: s_axi_rdata <= HAS_ARQ_DIAG ? 32'h41510101 : 0;
                    46: s_axi_rdata <= have_arq ? link_arq[31:0] : 0;
                    47: s_axi_rdata <= have_arq ? link_arq[63:32] : 0;
                    48: s_axi_rdata <= have_arq ? link_arq[95:64] : 0;
                    49: s_axi_rdata <= scan_control;
                    50: s_axi_rdata <= {29'd0,control_status};
                    51: s_axi_rdata <= acl_payload[31:0];
                    52: s_axi_rdata <= acl_payload[63:32];
                    53: s_axi_rdata <= acl_payload[95:64];
                    54: s_axi_rdata <= acl_payload[127:96];
                    55: s_axi_rdata <= acl_payload[159:128];
                    56: s_axi_rdata <= acl_payload[191:160];
                    57: s_axi_rdata <= acl_payload[223:192];
                    58: s_axi_rdata <= HAS_ACL ? {30'd0,dm1_sequence,acl_dh1} : 0;
                    60: s_axi_rdata <= scan_value;
                    61: s_axi_rdata <= {29'd0,scan_status};
                    62: s_axi_rdata <= cod_value;
                    63: s_axi_rdata <= {29'd0,cod_status};
                    64: s_axi_rdata <= HAS_ID1_DIAG ? 32'h49440101 : 0;
                    65: s_axi_rdata <= HAS_ID1_DIAG && link_valid ? link_id1 : 0;
                    66: s_axi_rdata <= HAS_SLOT_DIAG ? 32'h534c0101 : 0;
                    67: s_axi_rdata <= HAS_SLOT_DIAG && link_valid && link_task==radio_task_id ? link_slot : 0;
                    68: s_axi_rdata <= HAS_POLL_DIAG ? 32'h504f0101 : 0;
                    69: s_axi_rdata <= have_poll_diag ? {16'd0,link_poll} : 0;
                    70: s_axi_rdata <= HAS_HISTORY_DIAG ? 32'h53480101 : 0;
                    71: s_axi_rdata <= HAS_HISTORY_DIAG && !start_accepted && !link_request && link_task==radio_task_id ? link_history : 0;
                    72: s_axi_rdata <= HAS_SEQN ? 32'h53510101 : 0;
                    73: s_axi_rdata <= have_sequence ? {27'd0,link_sequence} : 0;
                    74: s_axi_rdata <= sealed_cap ? 32'h53450101 : 0;
                    75: s_axi_rdata <= sealed_cap ? {27'd0,sealed_status} : 0;
                    76: s_axi_rdata <= sealed_cap ? sealed_ticket : 0;
                    77: s_axi_rdata <= sealed_cap ? sealed_completed : 0;
                    78: s_axi_rdata <= sealed_cap ? sealed_rejected : 0;
                    79: s_axi_rdata <= sealed_cap ? sealed_aborted : 0;
                    89: s_axi_rdata <= rx_cap ? 32'h53520101 : 0;
                    90: s_axi_rdata <= {23'd0,rx_status};
                    91: s_axi_rdata <= rx_token;
                    92: s_axi_rdata <= rx_record[31:0];
                    93: s_axi_rdata <= rx_record[63:32];
                    94: s_axi_rdata <= rx_record[95:64];
                    95: s_axi_rdata <= rx_record[127:96];
                    96: s_axi_rdata <= rx_record[159:128];
                    97: s_axi_rdata <= {16'd0,rx_record[175:160]};
                    105: s_axi_rdata <= HAS_TRACK_STATS && WINDOW_RADIO && C_S_AXI_ADDR_WIDTH>=9 &&
                        link_valid && link_eligible && !link_busy && !link_request && !start_accepted &&
                        !task_stop && br_mode && radio_active && link_task==radio_task_id && link_track[255:253]!=3'd6 ?
                        {24'h534c02,4'd0,1'b1,link_track[255:253]} : 32'd0;
                    106: s_axi_rdata <= HAS_RESUME_TX && sealed_cap && resume_capable && !rx_cap ? 32'h53432401 : 0;
                    104: begin
                        if (HAS_RESUME_TX && rx_cap && resume_capable) s_axi_rdata <= 32'h50520101;
                        else s_axi_rdata <= 0;
                    end
                    default: s_axi_rdata <= 0;
                endcase
            end else if (s_axi_rready) s_axi_rvalid <= 0;
        end
    end
endmodule

module br_reset_hub(
    input wire axi_clk,radio_clk,axi_rstn,radio_rstn,grant,
    output wire axi_ready,radio_ready,axi_released,radio_released
);
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] axi_from_axi_rstn_release;
    always @(posedge axi_clk or negedge axi_rstn)
        if(!axi_rstn) axi_from_axi_rstn_release<=0; else axi_from_axi_rstn_release<={axi_from_axi_rstn_release[0],1'b1};
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] axi_from_radio_rstn_release;
    always @(posedge axi_clk or negedge radio_rstn)
        if(!radio_rstn) axi_from_radio_rstn_release<=0; else axi_from_radio_rstn_release<={axi_from_radio_rstn_release[0],1'b1};
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] axi_from_grant_release;
    always @(posedge axi_clk or negedge grant)
        if(!grant) axi_from_grant_release<=0; else axi_from_grant_release<={axi_from_grant_release[0],1'b1};
    assign axi_ready=axi_from_axi_rstn_release[1] && axi_from_radio_rstn_release[1];
    assign axi_released=axi_ready && axi_from_grant_release[1];
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_from_axi_rstn_release;
    always @(posedge radio_clk or negedge axi_rstn)
        if(!axi_rstn) radio_from_axi_rstn_release<=0; else radio_from_axi_rstn_release<={radio_from_axi_rstn_release[0],1'b1};
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_from_radio_rstn_release;
    always @(posedge radio_clk or negedge radio_rstn)
        if(!radio_rstn) radio_from_radio_rstn_release<=0; else radio_from_radio_rstn_release<={radio_from_radio_rstn_release[0],1'b1};
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_from_grant_release;
    always @(posedge radio_clk or negedge grant)
        if(!grant) radio_from_grant_release<=0; else radio_from_grant_release<={radio_from_grant_release[0],1'b1};
    assign radio_ready=radio_from_axi_rstn_release[1] && radio_from_radio_rstn_release[1];
    assign radio_released=radio_ready && radio_from_grant_release[1];
endmodule

module br_scan_cdc #(parameter integer LOCAL_COD=0, ONCE_SEED=0, INQUIRY=0) (
    input wire axi_clk,axi_ready,radio_clk,radio_ready,idle,write,full,
    input wire [31:0] value,
    output reg [31:0] held,published,
    output wire synced,
    output wire [2:0] status
);
    localparam [31:0] DEFAULTS=INQUIRY ? 32'hd8025000 : (LOCAL_COD || ONCE_SEED) ? 32'd0 : 32'h00120800;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] request_sync,done_sync;
    reg request,done,rejected;
    always @(posedge axi_clk or negedge axi_ready)
        if(!axi_ready) done_sync<=0; else done_sync<={done_sync[0],done};
    always @(posedge radio_clk or negedge radio_ready)
        if(!radio_ready) request_sync<=0; else request_sync<={request_sync[0],request};
    assign synced=axi_ready && !request && !done_sync[1];
    wire writable=idle && synced && (!ONCE_SEED || held[15:0]==0);
    wire valid_pair=value[31:16]!=0 && value[31:16]<=value[15:0];
    // A valid 05 DM1 staging write at 0xc4 has a zero upper halfword.
    wire valid_inquiry=value[31:28]==4'hd && !value[0] && value[12:0]>=13'd18 && value[12:0]<=13'd4096 &&
                       value[25:13]>=13'd17 && value[25:13]<=value[12:0];
    wire valid_value=INQUIRY ? valid_inquiry : ONCE_SEED ? (value[31:16]==0 && value[15:0]!=0) :
                     LOCAL_COD ? (value[31:24]==0 && value[1:0]==0) : valid_pair;
    wire accept=writable && full && valid_value;
    assign status={rejected,!synced,writable};
    always @(posedge axi_clk or negedge axi_ready) begin
        if(!axi_ready) begin held<=DEFAULTS;request<=0;rejected<=0;end
        else begin
            if(done_sync[1]) request<=0;
            if(write) begin
                rejected<=!accept;
                if(accept) begin held<=INQUIRY ? {4'hd,value[27:1],1'b0} : value;request<=1;end
            end
        end
    end
    always @(posedge radio_clk or negedge radio_ready) begin
        if(!radio_ready) begin published<=DEFAULTS;done<=0;end
        else begin
            if(request_sync[1] && !done) published<=held;
            done<=request_sync[1];
        end
    end
endmodule
`default_nettype wire
