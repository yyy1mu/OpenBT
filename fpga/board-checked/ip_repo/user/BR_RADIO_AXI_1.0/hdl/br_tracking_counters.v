`timescale 1ns/1ps
`default_nettype none
module br_tracking_counters (
    input wire clk,rst_n,enable,page_verified,poll_verified,sync_updated,
    input wire request,pending,drained,slot_valid,slot_missed,
    input wire sync_expired,sync_recovered,afh_accepted,afh_rejected,afh_active,
    input wire discontinuity,
    input wire [63:0] reply_tick,drained_tick,
    input wire [27:0] slot_tag,rx_tag,
    input wire [6:0] target,channel,rx_channel,
    input wire [2:0] window,
    output wire [255:0] stats
);
    reg was_enabled,valid,gap,mismatch,overflow;
    reg [15:0] count[0:10];
    reg [34:0] last_update;
    reg [37:0] last_slot;
    reg [10:0] pulse;
    reg [34:0] rx_q;
    reg [37:0] slot_q;
    reg [6:0] target_q;
    reg gap_q;
    reg [63:0] expected_q,receipt_q;
    wire [10:0] events={pulse[10:4],pulse[3] && expected_q==receipt_q,pulse[2:0]};
    wire [10:0] full;
    genvar i;
    generate for(i=0;i<11;i=i+1) begin : counters
        assign full[i]=&count[i];
        assign stats[16*i+:16]=count[i];
        always @(posedge clk) begin
            if(!rst_n || (enable && (!was_enabled || page_verified))) count[i]<=0;
            else if(events[i] && !full[i]) count[i]<=count[i]+1'b1;
        end
    end endgenerate
    assign stats[255:176]={(rst_n && enable) ? window : 3'd6,overflow,mismatch,gap,valid,last_slot,last_update};
    always @(posedge clk) begin
        was_enabled<=rst_n && enable;
        pulse<=rst_n && was_enabled && enable && valid && !page_verified ?
            {afh_active && slot_valid,afh_rejected,afh_accepted,sync_recovered,sync_expired,
             slot_missed,slot_valid,drained && pending,request,sync_updated,poll_verified} : 11'd0;
        expected_q<=reply_tick;
        receipt_q<=drained_tick;
        rx_q<={rx_tag,rx_channel};
        slot_q<={slot_tag,channel,window};
        target_q<=target;
        gap_q<=rst_n && was_enabled && enable && valid && !page_verified && discontinuity;
        if(!rst_n || (enable && (!was_enabled || page_verified))) begin
            valid<=rst_n && enable && page_verified;
            gap<=0;
            mismatch<=0;
            overflow<=0;
            last_update<=0;
            last_slot<=0;
        end else begin
            if(gap_q) gap<=1;
            if(|(events & full)) overflow<=1;
            if(events[1]) last_update<=rx_q;
            if(events[4]) begin
                last_slot<=slot_q;
                if(slot_q[9:3]!=target_q) mismatch<=1;
            end
        end
    end
endmodule

module br_arq_counters (
    input wire clk,rst_n,enable,page_verified,live,
    input wire selected,retry,attempt_drained,acked,duplicate,
    output wire [95:0] stats
);
    reg was_enabled,valid,was_retry,has_drained;
    reg [5:0] pulse;
    reg [15:0] count[0:5];
    wire clear=!rst_n || (enable && (!was_enabled || page_verified));
    wire capture=enable && valid && live;
    always @(posedge clk) begin
        was_enabled<=rst_n && enable;
        if(clear) valid<=rst_n && enable && page_verified;
        if(clear || !capture || acked) begin
            was_retry<=0;
            has_drained<=0;
        end else begin
            if(selected) was_retry<=retry;
            if(attempt_drained) has_drained<=1;
        end
        pulse<=!clear && capture ? {duplicate,acked,attempt_drained && has_drained,
            attempt_drained && was_retry,attempt_drained,retry} : 6'd0;
    end
    genvar j;
    generate for(j=0;j<6;j=j+1) begin : counters
        assign stats[16*j+:16]=count[j];
        always @(posedge clk) begin
            if(clear) count[j]<=0;
            else if(pulse[j] && !(&count[j])) count[j]<=count[j]+1'b1;
        end
    end endgenerate
endmodule
`default_nettype wire
