`timescale 1ns/1ps
`default_nettype none
module br_r1t1_board_io (
    input wire radio_clk,board_rstn,axi_rstn,br_owned,adc_r1_mode,dac_r1_mode,
    (* X_INTERFACE_IGNORE = "true" *) input wire time_valid,
    input wire raw_jump,raw_strobe,raw_i_valid,raw_q_valid,
    input wire [63:0] raw_tick,
    input wire [15:0] raw_i,raw_q,
    input wire dac_enable_i,dac_enable_q,dac_valid_i,dac_valid_q,
    input wire [15:0] br_tx_i,br_tx_q,
    input wire br_mute,request,cancel,drained,
    (* X_INTERFACE_IGNORE = "true" *) input wire task_valid,
    input wire rf_ready,tx_slot,safe,
    input wire packet_ready,
    (* X_INTERFACE_IGNORE = "true" *) input wire session_valid,
    input wire link_encrypted,packet_encrypted,control_only,
    input wire [2:0] target,
    input wire [31:0] task_epoch,packet_epoch,task_id,packet_id,
    output wire [2:0] mode,
    output wire [31:0] epoch,
    output wire ready,accepted,busy,done,error,rx_enable,
    output wire [15:0] fast_dac_i,fast_dac_q,
    output wire dac_mute,loopback_inhibit,
    output wire [15:0] radio_adc_i,radio_adc_q,
    output wire radio_sample,
    output wire [63:0] radio_tick,
    output wire radio_src_ok,radio_gap,radio_jump,radio_dac_arm,
    output reg [7:0] align_diag
);
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] axi_release;
    always @(posedge radio_clk or negedge axi_rstn) begin
        if (!axi_rstn) axi_release <= 0;
        else axi_release <= {axi_release[0],1'b1};
    end
    reg restart_block,started;
    wire dma_idle = !dac_enable_i && !dac_enable_q;
    always @(posedge radio_clk) begin
        if (!board_rstn || !axi_release[1]) restart_block <= 1;
        else if (!br_owned && dma_idle) restart_block <= 0;
    end
    wire session = board_rstn && br_owned && !restart_block && axi_release[1];
    wire local_ready = adc_r1_mode && dac_r1_mode && dac_enable_i && dac_enable_q && time_valid;
    always @(posedge radio_clk) begin
        if (!session) started <= 0;
        else if (local_ready) started <= 1;
    end
    wire aligned_sample,pair_permit,align_fault,align_fault_start;
    wire [3:0] align_fault_detail;
    wire source_mismatch=raw_strobe!=(raw_i_valid && raw_q_valid);
    br_r1t1_sample_align align(.clk(radio_clk),.rst_n(board_rstn),.enable(session && started),
        .time_valid(local_ready),.time_jump(raw_jump || source_mismatch),
        .rx_i_valid(raw_i_valid),.rx_q_valid(raw_q_valid),.dac_i_valid(dac_valid_i),.dac_q_valid(dac_valid_q),
        .rx_tick(raw_tick),.rx_i(raw_i),.rx_q(raw_q),.sample_valid(aligned_sample),.tx_permit(pair_permit),.fault(align_fault),
        .sample_tick(radio_tick),.sample_i(radio_adc_i),.sample_q(radio_adc_q),
        .fault_start(align_fault_start),.fault_detail(align_fault_detail));
    always @(posedge radio_clk) begin
        if (!board_rstn || !br_owned) align_diag <= 0;
        else if (align_fault_start && align_diag == 0)
            align_diag <= {align_fault_detail,source_mismatch,raw_jump,
                           !(adc_r1_mode && dac_r1_mode && dac_enable_i && dac_enable_q),!time_valid};
    end
    assign radio_src_ok=pair_permit;
    assign radio_gap=!radio_src_ok;
    assign radio_jump=align_fault;
    assign radio_dac_arm=radio_src_ok;
    assign radio_sample=rx_enable && aligned_sample;
    assign loopback_inhibit=1'b1;
    obc_mode mode_control(
        .clk(radio_clk),.rst_n(board_rstn && axi_release[1]),.cancel(cancel),
        .request(request),.target(target),.drained(drained),.task_valid(task_valid),
        .task_epoch(task_epoch),.packet_epoch(packet_epoch),.task_id(task_id),.packet_id(packet_id),
        .link_encrypted(link_encrypted),.packet_encrypted(packet_encrypted),.control_only(control_only),
        .owned(session),.rf_ready(rf_ready),.time_valid(time_valid),.tx_slot(tx_slot),
        .safe(safe && radio_src_ok && !br_mute),.session_valid(session_valid),
        .packet_ready(packet_ready),.iq({br_tx_i,br_tx_q}),.dac({fast_dac_i,fast_dac_q}),
        .mute(dac_mute),.mode(mode),.epoch(epoch),.ready(ready),.accepted(accepted),
        .busy(busy),.done(done),.error(error),.rx_enable(rx_enable));
endmodule
`default_nettype wire
