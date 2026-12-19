`timescale 1ns/1ps
`default_nettype none
module br_link_snapshot (
    input wire axi_clk, axi_ready, radio_clk, radio_ready,
    input wire start_accepted, radio_active, radio_enable, request,
    input wire [31:0] task_id,
    input wire page_verified, poll_verified, sync_updated, sync_expired, sync_recovered, rx_afh_verified,
    input wire [18:0] page_diag,
    input wire [7:0] align_diag, null_diag,
    input wire [255:0] track_stats,
    input wire [95:0] arq_stats,
    input wire [76:0] page_fields,
    input wire [23:0] page_cod,
    input wire [63:0] packet_tick,
    input wire [27:0] poll_slot_tag,
    input wire [6:0] poll_channel,
    output wire busy, output reg valid, eligible,
    output reg [31:0] record_task,
    output wire [32:0] flags,
    output wire [7:0] null_flags,
    output wire [255:0] track_snapshot,
    output wire [95:0] arq_snapshot,
    output wire [76:0] fields,
    output wire [23:0] cod,
    output wire [63:0] stamp,
    output wire [27:0] tag,
    output wire [6:0] channel,
    input wire [31:0] id1_diag,
    output wire [31:0] id1_snapshot,
    input wire [31:0] slot_diag,
    output wire [31:0] slot_snapshot,
    input wire [15:0] poll_diag,
    output wire [15:0] poll_snapshot,
    input wire history_active,
    input wire [31:0] history_diag,
    output wire [31:0] history_snapshot,
    input wire [4:0] sequence_state,
    output wire [4:0] sequence_snapshot
);

    reg was_enabled;
    always @(posedge radio_clk or negedge radio_ready)
        if (!radio_ready) was_enabled <= 0;
        else was_enabled <= radio_enable;
    reg [5:0] live_flags;
    reg [18:0] live_page_diag;
    reg [7:0] live_align_diag;
    reg [76:0] live_fields;
    reg [23:0] live_cod;
    reg [63:0] live_stamp;
    reg [27:0] first_tag;
    reg [6:0] first_channel;
    always @(posedge radio_clk) begin
        if (!radio_ready) begin
            live_flags <= 0;
            live_page_diag <= 0;
            live_align_diag <= 0;
        end else begin
            if (radio_enable)
                live_page_diag <= was_enabled ? live_page_diag | page_diag : page_diag;
            if (radio_enable && (!was_enabled || live_align_diag == 0))
                live_align_diag <= align_diag;
            if (radio_enable && page_verified) begin
                live_fields <= page_fields;
                live_cod <= page_cod;
                live_stamp <= packet_tick;
                live_flags <= 6'b000001;
            end else if (radio_enable && !was_enabled) begin
                live_flags <= 0;
            end else if (radio_enable && live_flags[0]) begin
                live_flags[5:2] <= live_flags[5:2] | {rx_afh_verified,sync_recovered,sync_expired,sync_updated};
                if (poll_verified && !live_flags[1]) begin
                    live_flags[1] <= 1;
                    first_tag <= poll_slot_tag;
                    first_channel <= poll_channel;
                end
            end
        end
    end

    reg req, ack;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] req_sync, ack_sync;
    localparam WIDTH = 5+32+16+32+32+96+24+256+8+33+77+64+28+7;
    reg [WIDTH-1:0] held, published;
    always @(posedge radio_clk or negedge radio_ready) begin
        if (!radio_ready) begin
            req_sync <= 0;
            ack <= 0;
        end else begin
            req_sync <= {req_sync[0],req};
            ack <= req_sync[1];
        end
    end
    always @(posedge radio_clk)
        if (req_sync[1] && !ack)
            held <= {sequence_state,history_diag,poll_diag,slot_diag,id1_diag,arq_stats,live_cod,track_stats,null_diag,live_align_diag,live_page_diag,live_flags,live_fields,live_stamp,first_tag,first_channel};

    wire [31:0] published_history;
    wire [31:0] published_slot;
    wire [15:0] published_poll;
    // Revocation can precede the first enabled radio edge, leaving the prior task's retained word.
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] sampled_sync;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] history_sync;
    reg sampled_task,history_sampled,history_published;
    always @(posedge axi_clk or negedge axi_ready) begin
        if(!axi_ready) begin
            history_sync<=0;
            history_sampled<=0;
            history_published<=0;
            sampled_sync<=0;
            sampled_task<=0;
        end else begin
            history_sync<={history_sync[0],history_active};
            if(start_accepted) begin
                history_sampled<=0;
                history_published<=0;
            end else begin
                if(history_sync[1]) history_sampled<=1;
                if(req && ack_sync[1]) history_published<=history_sampled;
            end
            sampled_sync<={sampled_sync[0],was_enabled};
            if(start_accepted) sampled_task<=0;
            else if(sampled_sync[1]) sampled_task<=1;
        end
    end
    wire current_sample=valid && eligible && sampled_task && record_task==task_id;
    assign slot_snapshot=current_sample ? published_slot : 32'd0;
    assign poll_snapshot=current_sample ? published_poll : 16'd0;
    assign history_snapshot=valid && eligible && !busy && history_published && record_task==task_id ? published_history : 32'd0;
    assign {sequence_snapshot,published_history,published_poll,published_slot,id1_snapshot,arq_snapshot,cod,track_snapshot,null_flags,flags,fields,stamp,tag,channel} = published;
    assign busy = req || ack_sync[1];
    reg awaiting_enable;
    always @(posedge axi_clk or negedge axi_ready) begin
        if (!axi_ready) begin
            req <= 0;
            ack_sync <= 0;
            awaiting_enable <= 0;
            eligible <= 0;
            valid <= 0;
            record_task <= 0;
        end else begin
            ack_sync <= {ack_sync[0],ack};
            if (req && ack_sync[1]) begin
                req <= 0;
                if (eligible && record_task == task_id) valid <= 1;
            end
            if (start_accepted) begin
                awaiting_enable <= 1;
                eligible <= 0;
                valid <= 0;
            end else if (awaiting_enable && radio_active) begin
                awaiting_enable <= 0;
                eligible <= 1;
            end else if (request && eligible && !busy) begin
                req <= 1;
                record_task <= task_id;
                valid <= 0;
            end
        end
    end
    always @(posedge axi_clk)
        if (req && ack_sync[1] && eligible && record_task == task_id) published <= held;
endmodule
`default_nettype wire
