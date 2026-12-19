`timescale 1ns/1ps
`default_nettype none
module br_dh1_rx (
    input wire clk,rst_n,abort_rx,body_start,dh1_start,symbol_valid,symbol,
    input wire [6:0] payload_whitening,
    input wire [7:0] central_uap,
    input wire header_seqn,sealed_mode,
    output reg packet_verified,
    output wire [255:0] packet_data,
    output wire packet_seqn
);
    reg active,valid_q,symbol_q,candidate_seqn;
    reg [6:0] whitening,octet_prefix;
    reg [8:0] bit_index,last_bit;
    reg [7:0] seed;
    reg encrypted;
    reg [15:0] crc;
    reg [255:0] bytes_q;
    wire plain=symbol_q^whitening[6];
    wire [15:0] next_crc=(crc>>1)^((crc[0]^plain) ? 16'h8408 : 16'd0);
    wire [7:0] octet={plain,octet_prefix};
    wire capture=active && valid_q && bit_index<last_bit-8'd15;
    assign packet_data=packet_verified ? bytes_q : 256'd0;
    assign packet_seqn=packet_verified && candidate_seqn;

    genvar k;
    generate for(k=0;k<8;k=k+1) begin: reverse_uap
        always @(posedge clk) if(body_start) seed[k]<=central_uap[7-k];
    end endgenerate
    generate for(k=0;k<32;k=k+1) begin: capture_bytes
        always @(posedge clk) begin
            if(dh1_start) bytes_q[8*k+:8]<=0;
            else if(capture && bit_index==8*k+7) bytes_q[8*k+:8]<=octet;
        end
    end endgenerate

    // Delay symbols one clock so a contiguous first payload bit survives the header pulse.
    always @(posedge clk) begin
        valid_q<=symbol_valid;
        symbol_q<=symbol;
        packet_verified<=0;
        if(!rst_n || abort_rx || body_start) active<=0;
        else if(dh1_start) begin
            active<=1;
            whitening<=payload_whitening;
            candidate_seqn<=header_seqn;
            crc<={seed,8'd0};
            bit_index<=0;
            encrypted<=sealed_mode;
            last_bit<=9'd271;
        end else if(active && encrypted!=sealed_mode) active<=0;
        else if(active && valid_q) begin
            octet_prefix<=octet[7:1];
            whitening<={whitening[5:0],1'b0}^(whitening[6] ? 7'h11 : 7'd0);
            bit_index<=bit_index+1'b1;
            crc<=next_crc;
            if(bit_index==7) begin
                if(octet[7:3]>27 || (octet[1:0]!=1 && octet[1:0]!=2)) active<=0;
                last_bit<={1'b0,octet[7:3],3'b000}+(encrypted ? 9'd55 : 9'd23);
            end
            if(bit_index==last_bit) begin
                active<=0;
                packet_verified<=next_crc==0;
            end
        end
    end
endmodule
`default_nettype wire
