`timescale 1ns/1ps
`default_nettype none
module br_inquiry_tuner(
    input wire clk,rst_n,enable,tune,response_tune,
    input wire [6:0] scan_channel,response_channel,
    output wire next_tune,
    output wire [6:0] next_channel,
    output reg window_tune,
    output reg [6:0] window_channel,
    input wire ready,dac_valid,valid,last,converted_valid,
    input wire [63:0] dac_tick,converted_tick,
    input wire [15:0] converted_i,converted_q,
    output wire tx_permit,feed_valid,feed_last,
    output reg [15:0] feed_i,feed_q,
    output reg pipe_fault
);
    assign next_tune=rst_n && enable && (response_tune || tune);
    assign next_channel=response_tune ? response_channel : scan_channel;
    always @(posedge clk) begin
        window_tune<=next_tune;
        window_channel<=next_channel;
    end

    // At two clocks per DAC sample the mixer returns on the idle edge
    // immediately before the fourth following DAC strobe.
    reg [3:0] pending,ending;
    reg [63:0] tags[0:3];
    reg received;
    integer k;
    assign tx_permit=rst_n && enable && response_tune && ready && !pipe_fault;
    assign feed_valid=tx_permit && received;
    assign feed_last=feed_valid && ending[3];
    always @(posedge clk) begin
        pipe_fault<=0;
        received<=0;
        if(!tx_permit) pending<=0;
        else if(dac_valid) begin
            pending<={pending[2:0],valid};
            ending<={ending[2:0],last};
            tags[0]<=dac_tick;
            for(k=1;k<4;k=k+1) tags[k]<=tags[k-1];
        end else if(pending[3]) begin
            if(!converted_valid || converted_tick!=tags[3]) pipe_fault<=1;
            else begin
                received<=1;
                feed_i<=converted_i;feed_q<=converted_q;
            end
        end
    end
endmodule
`default_nettype wire
