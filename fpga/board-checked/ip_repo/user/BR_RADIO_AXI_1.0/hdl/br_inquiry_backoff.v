`timescale 1ns/1ps
`default_nettype none
module br_inquiry_backoff(
    input wire clk,rst_n,slot_edge,fhs_done,seed_valid,
    input wire [15:0] seed,interval_slots,
    output wire eligible,phase_advance,
    output reg [9:0] rand_slots
);
    reg [15:0] prng;
    reg [10:0] remaining;
    wire seeded=|prng;
    wire accept=seeded && remaining==0 && fhs_done;
    wire [9:0] draw=interval_slots<16'd2048 ? {3'b000,prng[6:0]} : prng[9:0];
    wire [15:0] shift[0:19];
    assign shift[0]=prng;
    genvar i;
    generate for(i=0;i<19;i=i+1) begin : lfsr
        assign shift[i+1]=(shift[i]>>1)^({16{shift[i][0]}} & 16'hb400);
    end endgenerate
    assign eligible=rst_n && seeded && remaining==0 && !fhs_done;
    assign phase_advance=rst_n && ((accept && draw==0) || (slot_edge && remaining==1));
    always @(posedge clk) begin
        if(!rst_n) begin prng<=0;remaining<=0;rand_slots<=0;end
        else if(!seeded) begin
            if(seed_valid) prng<=seed;
        end else if(accept) begin
            prng<=shift[19];
            rand_slots<=draw;
            // Only full slots after the tagged FHS drain count toward RAND.
            remaining<={1'b0,draw}+((draw!=0) && !slot_edge);
        end else if(slot_edge && remaining!=0) remaining<=remaining-1'b1;
    end
endmodule
`default_nettype wire
