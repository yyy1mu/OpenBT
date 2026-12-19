`timescale 1ns/1ps
`default_nettype none
// Standard GIAC scan. Present the ID start CLKN while preparing its reply.
// fhs_done is a one-clock tagged completion from the inquiry transmitter.
module br_inquiry_channels(
    input wire clk,rst_n,enable,fhs_done,
    input wire [27:0] clkn,
    output wire valid,
    output wire [4:0] scan_x,response_x,
    output reg [4:0] offset,
    output wire [6:0] scan_channel,response_channel
);
    localparam [27:0] GIAC=28'h09e8b33;
    wire [4:0] rx_phase=clkn[16:12]+offset;
    wire [4:0] tx_phase=rx_phase+(&clkn[11:1]);
    wire [5:0] rx_tag,tx_tag;
    reg [4:0] filled;
    always @(posedge clk) begin
        if(!rst_n) offset<=0;
        else if(enable && fhs_done) offset<=offset+1'b1;
        if(!rst_n || !enable) filled<=0;
        else filled<={filled[3:0],1'b1};
    end
    br_page_channel scan(.clk(clk),.address(GIAC),.phase(rx_phase),.reply(1'b0),
        .phase_tag(rx_tag),.channel(scan_channel),.next_phase_tag(),.next_channel());
    br_page_channel response(.clk(clk),.address(GIAC),.phase(tx_phase),.reply(1'b1),
        .phase_tag(tx_tag),.channel(response_channel),.next_phase_tag(),.next_channel());
    assign scan_x=rx_tag[5:1];
    assign response_x=tx_tag[5:1];
    assign valid=rst_n && enable && !fhs_done && filled[4] && rx_tag=={rx_phase,1'b0} && tx_tag=={tx_phase,1'b1};
endmodule
`default_nettype wire
