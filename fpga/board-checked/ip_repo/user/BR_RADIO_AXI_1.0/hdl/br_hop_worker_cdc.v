`timescale 1ns / 1ps
`default_nettype none
module br_hop_worker_cdc #(parameter integer STAGE_REQUEST=0) (
    input wire rf_clk,ctrl_clk,rf_rstn,ctrl_rstn,live,cancel,start,adaptive,bank,
    input wire [27:0] address,packet_clock,
    input wire [2:0] central_slots,
    input wire [79:0] channel_map,
    output wire busy,result_valid,
    output reg result_error,result_bank,
    output reg [27:0] result_tag,
    output reg [6:0] channel,
    output wire rf_ready
);
    assign rf_ready=rf_rstn;
    wire request_busy,request_pulse,response_busy,response_pulse;
    wire [140:0] request_word;
    wire [36:0] response_word;
    wire ctrl_bank,ctrl_adaptive;
    wire [27:0] ctrl_address,ctrl_tag,worker_tag;
    wire [2:0] ctrl_slots;
    wire [79:0] ctrl_map;
    wire [27:0] response_tag;
    wire response_bank,response_error;
    wire [6:0] response_channel,worker_channel;
    assign {ctrl_bank,ctrl_adaptive,ctrl_address,ctrl_tag,ctrl_slots,ctrl_map}=request_word;
    assign {response_tag,response_bank,response_error,response_channel}=response_word;
    reg inflight,poisoned,admitted,working,queued_bank;
    reg [27:0] queued_tag;
    wire worker_valid,worker_error;
    wire killed=!live || cancel || packet_clock!=queued_tag || bank!=queued_bank;
    assign busy=!rf_rstn || inflight || request_busy;
    wire submit=live && !cancel && start && !busy;
    wire dispatch=request_pulse && !working;
    wire send=working && worker_valid && !response_busy;
    assign result_valid=admitted && rf_rstn && live && !cancel && result_tag==packet_clock && result_bank==bank;

    wire request_start;
    wire [140:0] request_data;
    wire [140:0] offered={bank,adaptive,address,packet_clock,central_slots,channel_map};
    generate if(STAGE_REQUEST) begin : staged_request
        reg launch;
        reg [140:0] snapshot;
        always @(posedge rf_clk) snapshot<=offered;
        always @(posedge rf_clk or negedge rf_rstn) begin
            if(!rf_rstn) launch<=0;
            else launch<=submit;
        end
        assign request_start=launch;
        assign request_data=snapshot;
    end else begin : direct_request
        assign request_start=submit;
        assign request_data=offered;
    end endgenerate
    oc_hold_xfer #(.W(141)) request_xfer(.sclk(rf_clk),.srstn(rf_rstn),.start(request_start),
        .sdata(request_data),.busy(request_busy),
        .dclk(ctrl_clk),.drstn(ctrl_rstn),.dpulse(request_pulse),.ddata(request_word));
    oc_hold_xfer #(.W(37)) response_xfer(.sclk(ctrl_clk),.srstn(ctrl_rstn),.start(send),
        .sdata({worker_tag,ctrl_bank,worker_error,worker_channel}),.busy(response_busy),
        .dclk(rf_clk),.drstn(rf_rstn),.dpulse(response_pulse),.ddata(response_word));
    br_connection_channel worker(.clk(ctrl_clk),.live(ctrl_rstn),.start(dispatch),
        .adaptive(ctrl_adaptive),.address(ctrl_address),.packet_clock(ctrl_tag),.central_slots(ctrl_slots),
        .channel_map(ctrl_map),.busy(),.result_valid(worker_valid),.result_error(worker_error),
        .result_tag(worker_tag),.channel(worker_channel));

    always @(posedge ctrl_clk or negedge ctrl_rstn) begin
        if(!ctrl_rstn) working<=0;
        else if(dispatch) working<=1;
        else if(send) working<=0;
    end
    always @(posedge rf_clk or negedge rf_rstn) begin
        if(!rf_rstn) begin
            inflight<=0;poisoned<=0;admitted<=0;queued_tag<=0;queued_bank<=0;
            result_error<=0;result_bank<=0;result_tag<=0;channel<=0;
        end else begin
            admitted<=0;
            if(submit) begin
                inflight<=1;poisoned<=0;queued_tag<=packet_clock;queued_bank<=bank;
            end else if(inflight) begin
                if(killed) poisoned<=1;
                if(response_pulse) begin
                    inflight<=0;
                    if(!poisoned && !killed && response_tag==queued_tag && response_bank==queued_bank) begin
                        admitted<=1;result_error<=response_error;result_bank<=response_bank;
                        result_tag<=response_tag;channel<=response_channel;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
