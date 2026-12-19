`timescale 1ns/1ps
`default_nettype none
// Only clear ACL-C can trigger SET_AFH. Sealed CRC success is not MIC authentication.
module br_dm1_afh_rx #(parameter integer SEALED_DM1_RX=0,RESUME_RX=0) (
    input wire clk,rst_n,abort_rx,dm1_start,symbol_valid,symbol,
    input wire [6:0] payload_whitening,
    input wire [7:0] central_uap,
    input wire header_seqn,
    output reg verified,mode,seqn,
    output reg [31:0] instant,
    output reg [79:0] channel_map,
    output reg packet_verified,
    output wire [143:0] packet_data,
    output wire packet_seqn,
    input wire sealed_mode,resume_mode,
    output reg resume_crc_ok,
    output reg sealed_crc_ok,
    output wire [175:0] sealed_data,
    output wire sealed_seqn
);
    localparam integer OCTETS=SEALED_DM1_RX ? 22 : 18;
    reg sealed_frame,paused_frame,resume_frame;
    reg active;
    reg [6:0] whitening;
    reg [3:0] symbol_count,bits_left;
    reg [7:0] bit_index,crc_last_bit;
    reg [13:0] word_prefix;
    reg [4:0] syndrome;
    wire [4:0] next_syndrome={syndrome[3:0],symbol}^(syndrome[4] ? 5'h15 : 5'd0);
    wire [10:0] fix;
    br_fec23_correction fec23(.syndrome(next_syndrome),.fix(fix));
    reg [9:0] decoded;
    reg [135:0] payload;
    reg [15:0] crc;
    reg candidate_seqn;
    wire plain=decoded[9]^whitening[6];
    wire [7:0] first_octet={plain,payload[135:129]};
    wire start_length=RESUME_RX && paused_frame && first_octet[7:3]==17;
    wire [15:0] next_crc=(crc>>1)^((crc[0]^plain) ? 16'h8408 : 16'd0);
    reg [OCTETS*8-1:0] bytes_q;
    wire start_pdu=bytes_q[1:0]==3 && bytes_q[15:9]==7'd17;
    reg [6:0] octet_prefix;
    wire byte_ready=active && bits_left!=0 && bit_index<crc_last_bit-8'd15;
    always @(posedge clk) if(active && bits_left!=0) octet_prefix<={plain,octet_prefix[6:1]};
    genvar octet;
    generate for(octet=0;octet<OCTETS;octet=octet+1) begin : capture_bytes
        always @(posedge clk) begin
            if(!rst_n || abort_rx || dm1_start) bytes_q[8*octet+:8]<=0;
            else if(byte_ready && bit_index==8*octet+7) bytes_q[8*octet+:8]<={plain,octet_prefix};
        end
    end endgenerate
    assign packet_data=packet_verified ? bytes_q[143:0] : 144'd0;
    assign sealed_data=(sealed_crc_ok || resume_crc_ok) ? bytes_q : 176'd0;
    assign sealed_seqn=(sealed_crc_ok || resume_crc_ok) && candidate_seqn;
    assign packet_seqn=packet_verified && candidate_seqn;
    wire [7:0] seed;
    genvar j;
    generate for(j=0;j<8;j=j+1) assign seed[j]=central_uap[7-j]; endgenerate
    // Abort invalidates the frame. A complete SET_AFH overwrites all 136 bits before publication.
    always @(posedge clk) begin
        if(active && bits_left!=0 && bit_index<8'd136) payload<={plain,payload[135:1]};
    end
    always @(posedge clk) begin
        verified<=0; packet_verified<=0; sealed_crc_ok<=0; resume_crc_ok<=0;
        if(!rst_n || abort_rx) active<=0;
        else if(dm1_start) begin
            active<=!sealed_mode || SEALED_DM1_RX;
            sealed_frame<=sealed_mode && SEALED_DM1_RX;
            paused_frame<=RESUME_RX && sealed_mode && SEALED_DM1_RX && resume_mode;
            resume_frame<=0;
            symbol_count<=0; bits_left<=0; bit_index<=0; crc_last_bit<=8'hff; syndrome<=0;
            whitening<=payload_whitening; crc<={seed,8'd0}; candidate_seqn<=header_seqn;
        end else if(sealed_mode!=sealed_frame || (RESUME_RX && sealed_frame && resume_mode!=paused_frame)) active<=0;
        else if(active) begin
            if(symbol_valid) begin
                word_prefix<={word_prefix[12:0],symbol};
                if(symbol_count==14) begin
                    symbol_count<=0; syndrome<=0;
                    if(!fix[10]) active<=0;
                    else begin decoded<=word_prefix[13:4]^fix[9:0];bits_left<=10;end
                end else begin symbol_count<=symbol_count+1'b1;syndrome<=next_syndrome;end
            end
            if(bits_left!=0) begin
                decoded<={decoded[8:0],1'b0}; bits_left<=bits_left-1'b1;
                whitening<={whitening[5:0],1'b0}^(whitening[6] ? 7'h11 : 7'd0);
                bit_index<=bit_index+1'b1; crc<=next_crc;
                if(bit_index==7) begin
                    if(first_octet[7:3]>17 || first_octet[1:0]==0) active<=0;
                    resume_frame<=start_length;
                    crc_last_bit<={first_octet[7:3],3'b000}+(sealed_frame && !start_length ? 8'd55 : 8'd23);
                end
                if(bit_index==crc_last_bit) begin
                    active<=0;
                    sealed_crc_ok<=sealed_frame && !resume_frame && next_crc==0;
                    resume_crc_ok<=RESUME_RX && resume_frame && start_pdu && next_crc==0;
                    packet_verified<=!sealed_frame && next_crc==0;
                    if(!sealed_frame && next_crc==0 && bit_index==151 && payload[1:0]==2'b11 && payload[7:3]==16 &&
                       payload[15:8]==8'h78 && payload[55:49]==0) begin
                        instant<=payload[47:16];mode<=payload[48];channel_map<=payload[135:56];
                        seqn<=candidate_seqn;verified<=1;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
