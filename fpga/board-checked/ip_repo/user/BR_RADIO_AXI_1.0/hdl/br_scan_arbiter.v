`timescale 1ns/1ps
`default_nettype none
module br_scan_arbiter(
    input wire clk,rst_n,enable,link,slot_edge,page_enable,inquiry_enable,
    input wire [15:0] page_interval,page_width,inquiry_interval,inquiry_width,
    input wire page_due,page_hold,page_tune,
    input wire [6:0] page_channel,
    input wire inquiry_tune,inquiry_hold,iq_next_tune,
    input wire [6:0] iq_next_channel,
    output wire page_grant,inquiry_grant,inquiry_run,next_tune,window_tune,
    output wire [6:0] next_channel,window_channel
);
    localparam NONE=2'd0,PAGE=2'd1,INQUIRY=2'd2;
    wire live=rst_n && enable && !link;
    wire page_live=live && page_enable;
    wire iq_live=live && inquiry_enable;
    reg configured;
    reg [15:0] delay_slots;
    wire stagger=page_enable && page_width!=0 && page_width<inquiry_interval &&
        {1'b0,page_width}+{1'b0,inquiry_width}<={1'b0,page_interval};
    assign inquiry_run=iq_live && (!page_enable || (configured ? delay_slots==0 : !stagger));
    always @(posedge clk) begin
        if(!iq_live) begin configured<=0;delay_slots<=0;end
        else if(!configured) begin
            configured<=1;
            delay_slots<=stagger ? page_width-slot_edge : 16'd0;
        end else if(!page_enable) delay_slots<=0;
        else if(slot_edge && delay_slots!=0) delay_slots<=delay_slots-1'b1;
    end

    reg [1:0] owner,next_owner;
    reg prefer_iq;
    reg [4:0] overlap_slots;
    assign page_grant=page_live && owner==PAGE;
    assign inquiry_grant=inquiry_run && owner==INQUIRY;
    wire want_page=page_live && page_due && (page_grant || !page_hold);
    wire want_iq=inquiry_run && inquiry_tune && (inquiry_grant || !inquiry_hold);
    wire overlap=want_page && want_iq;
    always @(posedge clk) begin
        if(!page_live || !iq_live) begin prefer_iq<=0;overlap_slots<=0;end
        else if(!overlap) begin
            if(overlap_slots!=0) prefer_iq<=!prefer_iq;
            overlap_slots<=0;
        end else if(slot_edge) begin
            if(overlap_slots==17) begin prefer_iq<=!prefer_iq;overlap_slots<=0;end
            else overlap_slots<=overlap_slots+1'b1;
        end
    end
    always @* begin
        if(page_grant && page_hold) next_owner=PAGE;
        else if(inquiry_grant && inquiry_hold) next_owner=INQUIRY;
        else if(want_iq && (!want_page || prefer_iq)) next_owner=INQUIRY;
        else if(want_page) next_owner=PAGE;
        else next_owner=NONE;
    end
    assign next_tune=(next_owner==PAGE && page_tune) || (next_owner==INQUIRY && iq_next_tune);
    assign next_channel=next_owner==PAGE ? page_channel : iq_next_channel;
    reg tuned;
    reg [6:0] target;
    always @(posedge clk) begin
        owner<=next_owner;
        tuned<=next_tune;
        target<=next_channel;
    end
    assign window_tune=tuned && (page_grant || inquiry_grant);
    assign window_channel=target;
endmodule
`default_nettype wire
