`timescale 1ns/1ps
`default_nettype none
module br_poll_header_rx (
    input wire clk, rst_n, abort_rx, body_start, symbol_valid, symbol,
    input wire [27:0] slot_clock,
    input wire [2:0] lt_addr,
    input wire [7:0] central_uap,
    output reg dm1_start,dh1_start,seqn,
    output wire [6:0] payload_whitening,
    output reg verified,null_verified,arqn,flow,
    output reg [2:0] header_diag
);
    reg active,header_flow,header_arqn;
    reg [2:0] target;
    reg [1:0] repeat_idx, prior;
    reg [4:0] bit_idx;
    reg [6:0] whitening, prefix;
    assign payload_whitening=whitening;
    reg [7:0] hec;
    wire majority=(prior[0] & prior[1]) | (symbol & (|prior));
    wire plain=majority ^ whitening[6];
    wire [7:0] hec_seed;
    genvar k;
    generate for(k=0;k<8;k=k+1) begin : reverse_uap
        assign hec_seed[k]=central_uap[7-k];
    end endgenerate

    always @(posedge clk) begin
        header_diag <= 0;
        verified <= 0; dm1_start <= 0; dh1_start <= 0; null_verified <= 0; arqn <= 0; flow <= 0;
        if (!rst_n || abort_rx) active <= 0;
        else if (body_start) begin
            target <= lt_addr;
            active <= lt_addr!=0;
            bit_idx <= 0;
            repeat_idx <= 0;
            whitening <= {1'b1,slot_clock[6:1]};
            hec <= hec_seed;
        end else if (active && symbol_valid) begin
            prior <= {prior[0],symbol};
            if (repeat_idx!=2) repeat_idx <= repeat_idx+1'b1;
            else begin
                repeat_idx <= 0;
                bit_idx <= bit_idx+1'b1;
                whitening <= {whitening[5:0],1'b0} ^ (whitening[6] ? 7'h11 : 7'h00);
                if (bit_idx==7) header_flow<=plain;
                if (bit_idx==8) header_arqn<=plain;
                if (bit_idx==9) seqn<=plain;
                if (bit_idx<7) prefix <= {plain,prefix[6:1]};
                if (bit_idx<10) hec <= (hec>>1) ^ ((hec[0]^plain) ? 8'he5 : 8'h00);
                else begin
                    hec <= hec>>1;
                    if (hec[0]!=plain || prefix[2:0]!=target) begin
                        active <= 0;
                        header_diag <= prefix[2:0]!=target ? 3'b001 : 3'b010;
                    end
                    else if (bit_idx==17) begin
                        header_diag[2] <= prefix[6:3]!=4'h1;
                        null_verified <= prefix[6:3]==4'h0;
                        if (prefix[6:3]==4'h0 || prefix[6:3]==4'h1 || prefix[6:3]==4'h3 || prefix[6:3]==4'h4) begin
                            arqn <= header_arqn;
                            flow <= header_flow;
                        end
                        verified <= prefix[6:3]==4'h1;
                        dm1_start <= prefix[6:3]==4'h3;
                        dh1_start <= prefix[6:3]==4'h4;
                        active <= 0;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
