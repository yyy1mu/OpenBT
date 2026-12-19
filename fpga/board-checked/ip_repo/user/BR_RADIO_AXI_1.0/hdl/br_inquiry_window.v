`timescale 1ns/1ps
`default_nettype none
module br_inquiry_window(
    input wire clk,rst_n,enable,slot_edge,
    input wire [27:0] native_clock,
    input wire [15:0] interval_slots,window_slots,
    input wire seed_valid,
    input wire [15:0] seed,
    input wire reserved,response_owned,fhs_done,rf_ready,
    input wire [6:0] active_channel,
    output wire config_error,window_due,tune,listen,
    output wire [4:0] offset,
    output reg [4:0] scan_x,
    output reg [6:0] scan_channel,
    output wire [9:0] rand_slots
);
    reg configured,legal,started;
    reg [15:0] period,width,index;
    wire acceptable=interval_slots>=16'd18 && interval_slots<=16'd4096 && !interval_slots[0] &&
                    window_slots>=16'd17 && window_slots<=interval_slots;
    always @(posedge clk) begin
        if(!rst_n || !enable) begin
            configured<=0;legal<=0;started<=0;index<=0;
        end else if(!configured) begin
            configured<=1;legal<=acceptable;started<=slot_edge;
            period<=interval_slots;width<=window_slots;index<=0;
        end else if(slot_edge) begin
            started<=1;
            index<=!started || index+16'd1==period ? 16'd0 : index+16'd1;
        end
    end
    wire armed=rst_n && enable && configured && legal && started;
    assign config_error=rst_n && enable && configured && !legal;
    assign window_due=armed && index<width;

    wire eligible,advance,pair_valid;
    wire [4:0] pair_x;
    wire [6:0] pair_channel;
    wire [4:0] wanted_x=native_clock[16:12]+offset;
    reg cached;
    // The response owner retains its grant through the tagged drain pulse.
    br_inquiry_backoff guard(.clk(clk),.rst_n(rst_n),.slot_edge(slot_edge),
        .fhs_done(armed && response_owned && fhs_done),.seed_valid(seed_valid),.seed(seed),
        .interval_slots(period),.eligible(eligible),.phase_advance(advance),.rand_slots(rand_slots));
    br_inquiry_channels pairs(.clk(clk),.rst_n(rst_n),.enable(1'b1),.clkn(native_clock),
        .fhs_done(advance),.valid(pair_valid),.offset(offset),.scan_x(pair_x),
        .response_x(),.scan_channel(pair_channel),.response_channel());
    // A TX phase change one slot before the RX boundary must not interrupt RX.
    always @(posedge clk) begin
        if(!rst_n) cached<=0;
        else if(pair_valid) begin cached<=1;scan_x<=pair_x;scan_channel<=pair_channel;end
    end
    assign tune=window_due && eligible && !reserved && !response_owned && cached && scan_x==wanted_x;
    assign listen=tune && rf_ready && active_channel==scan_channel;
endmodule
`default_nettype wire
