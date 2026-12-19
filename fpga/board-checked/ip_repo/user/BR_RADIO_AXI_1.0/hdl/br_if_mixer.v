`timescale 1ns/1ps
`default_nettype none
// Signed 12-bit IQ at the converter boundary. phase_step describes RF minus LO.
module br_if_mixer #(parameter integer DOWNCONVERT=0) (
    input wire clk,rst_n,run,sample_valid,
    input wire [23:0] phase_step,
    input wire [63:0] sample_tick,
    input wire signed [11:0] in_i,in_q,
    output wire out_valid,
    output wire [63:0] out_tick,
    output wire signed [11:0] out_i,out_q
);
    // Including half a phase bin in the accumulator seed rounds the ROM address.
    localparam [23:0] HALF_BIN=24'h008000;
    reg [23:0] phase;
    wire [15:0] cos_word,sin_word;
    br_iq_sincos #(.MIXER_ROM(1)) lut(.clk(clk),.angle(phase[23:16]),
        .cosine(cos_word),.sine(sin_word));
    wire signed [11:0] c0=cos_word[15:4];
    wire signed [11:0] s0=sin_word[15:4];
    reg signed [11:0] i0,q0,i1,q1,i2,q2;
    reg signed [11:0] c1,s1,c2,s2;
    reg signed [23:0] ic,qs,is_product,qc;
    reg signed [24:0] sum_i,sum_q;
    localparam integer STAGES=6;
    reg [STAGES-1:0] valid;
    reg [63:0] tags[0:STAGES-1];
    integer n;
    reg signed [11:0] result_i,result_q;
    function signed [11:0] scale(input signed [24:0] sum);
        begin
            if(sum >= (25'sd2048 <<< 10)-25'sd512) scale=12'sd2047;
            else if(sum < (-25'sd2048 <<< 10)-25'sd512) scale=12'sh800;
            else scale=sum[21:10]+sum[9];
        end
    endfunction
    always @(posedge clk) begin
        if(!rst_n || !run) begin phase<=HALF_BIN;valid<=0;end
        else begin
            valid<={valid[STAGES-2:0],sample_valid};
            if(sample_valid) phase<=phase+phase_step;
        end
        tags[0]<=sample_tick;
        for(n=1; n<STAGES; n=n+1) tags[n]<=tags[n-1];
        i0<=in_i; q0<=in_q;
        i1<=i0; q1<=q0; c1<=c0; s1<=s0;
        i2<=i1; q2<=q1; c2<=c1; s2<=s1;
        ic<=i2*c2; qs<=q2*s2; is_product<=i2*s2; qc<=q2*c2;
        sum_i<=DOWNCONVERT ? ic+qs : ic-qs;
        sum_q<=DOWNCONVERT ? qc-is_product : qc+is_product;
        result_i<=scale(sum_i); result_q<=scale(sum_q);
    end
    assign out_valid=rst_n && run && valid[STAGES-1];
    assign out_tick=tags[STAGES-1];
    assign out_i=out_valid ? result_i : 12'sd0;
    assign out_q=out_valid ? result_q : 12'sd0;
endmodule
`default_nettype wire
