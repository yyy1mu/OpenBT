`timescale 1ns/1ps
`default_nettype none
// Start after matching this endpoint's page DAC and trailer. Caller aborts on
// window expiry, sample gaps or cancellation. Body bits arrive in air order.
module br_page_fhs_rx #(parameter integer PIPELINE_ABORT=0) (
    input wire clk, rst_n, abort_rx, body_start, symbol_valid, symbol,
    input wire [4:0] phase,
    input wire [7:0] local_uap,
    output wire verified,
    output wire [47:0] central_address,
    output wire [25:0] clk27_2,
    output wire [2:0] lt_addr,
    output wire [63:0] sync_word,
    output wire [23:0] central_cod
);
    localparam IDLE=0, HEADER=1, DATA=2, DRAIN=3, PARITY=4;
    reg [2:0] state;
    reg [6:0] whitening;
    wire [6:0] next_whitening={whitening[5:0],1'b0} ^ (whitening[6] ? 7'h11 : 0);
    reg [1:0] repeat_idx, repeats;
    reg [4:0] header_idx;
    reg [6:0] prefix;
    reg [7:0] hec;
    wire header_bit=((repeats[1]&repeats[0]) | (symbol & (|repeats))) ^ whitening[6];
    wire [7:0] seed;
    genvar j;
    generate for(j=0;j<8;j=j+1) begin : reverse_seed
        assign seed[j]=local_uap[7-j];
    end endgenerate

    reg [3:0] symbol_idx, group_idx, bits_left;
    reg [13:0] partial_word;
    reg [4:0] syndrome;
    wire [4:0] final_syndrome={syndrome[3:0],symbol} ^ (syndrome[4] ? 5'h15 : 0);
    wire [10:0] fix;
    br_fec23_correction fec23(.syndrome(final_syndrome),.fix(fix));
    reg [9:0] decoded;
    reg [7:0] bit_idx;
    reg [143:0] payload;
    reg [15:0] crc;
    wire plain=decoded[9]^whitening[6];
    wire [15:0] crc_next=(crc>>1) ^ ((crc[0]^plain) ? 16'h8408 : 0);
    wire [23:0] lap=payload[57:34];
    wire [5:0] barker=lap[23] ? 6'h13 : 6'h2c;
    reg [29:0] message_bits;
    reg [33:0] remainder;
    reg [4:0] parity_count;
    wire [33:0] remainder_next={remainder[32:0],1'b0} ^
                              ((remainder[33]^message_bits[29]) ? 34'h185713da9 : 0);

    reg abort_q,decoded_valid;
    reg [164:0] fields;
    always @(posedge clk) abort_q<=!rst_n || abort_rx;
    wire decoder_abort=PIPELINE_ABORT ? abort_q : abort_rx;
    wire blank=PIPELINE_ABORT && abort_q;
    assign verified=decoded_valid && !blank;
    assign {central_cod,central_address,clk27_2,lt_addr,sync_word}=blank ? 165'd0 : fields;
    always @(posedge clk) begin
        decoded_valid <= 0;
        if (!rst_n || (decoder_abort && (!PIPELINE_ABORT || !body_start))) begin
            state <= IDLE;
            fields <= 0;
        end else if (body_start) begin
            if(decoder_abort) fields<=0;
            state <= HEADER; whitening <= {2'b11,phase}; hec <= seed; crc <= {seed,8'd0};
            repeat_idx <= 0; header_idx <= 0; bits_left <= 0; bit_idx <= 0;
            group_idx <= 0; symbol_idx <= 0; syndrome <= 0;
        end else begin
            if (state==HEADER && symbol_valid) begin
                repeats <= {repeats[0],symbol};
                if (repeat_idx==2) begin
                    repeat_idx <= 0; header_idx <= header_idx+1'b1; whitening <= next_whitening;
                    if (header_idx<7) prefix <= {header_bit,prefix[6:1]};
                    if (header_idx<10) hec <= (hec>>1) ^ ((hec[0]^header_bit) ? 8'he5 : 0);
                    else if (header_bit!=hec[0] || prefix!=7'h10) state <= IDLE;
                    else begin
                        hec <= hec>>1;
                        if (header_idx==17) state <= DATA;
                    end
                end else repeat_idx <= repeat_idx+1'b1;
            end
            if (state==DATA && symbol_valid) begin
                partial_word <= {partial_word[12:0],symbol};
                if (symbol_idx==14) begin
                    symbol_idx <= 0; syndrome <= 0; group_idx <= group_idx+1'b1;
                    if (!fix[10]) state <= IDLE;
                    else begin
                        decoded <= partial_word[13:4]^fix[9:0];
                        bits_left <= 10;
                        if (group_idx==15) state <= DRAIN;
                    end
                end else begin
                    symbol_idx <= symbol_idx+1'b1; syndrome <= final_syndrome;
                end
            end
            if ((state==DATA || state==DRAIN) && bits_left!=0) begin
                decoded <= {decoded[8:0],1'b0}; bits_left <= bits_left-1'b1;
                bit_idx <= bit_idx+1'b1; whitening <= next_whitening; crc <= crc_next;
                if (bit_idx<144) payload <= {plain,payload[143:1]};
                if (bit_idx==159) begin
                    if (crc_next!=0 || payload[114:112]==0) state <= IDLE;
                    else begin
                        message_bits <= {barker,lap}^30'h20e12365;
                        remainder <= 0; parity_count <= 0; state <= PARITY;
                    end
                end
            end
            if (state==PARITY) begin
                message_bits <= {message_bits[28:0],1'b0}; remainder <= remainder_next;
                parity_count <= parity_count+1'b1;
                if (parity_count==29) begin
                    state <= IDLE;
                    if ((remainder_next ^ 34'h2bbcc54fc)==payload[33:0]) begin
                        decoded_valid <= 1;
                        fields <= {payload[111:88],payload[87:64],lap,payload[140:115],payload[114:112],barker,lap,payload[33:0]};
                    end
                end
            end
        end
    end
endmodule
module br_fec23_correction(input wire [4:0] syndrome, output wire [10:0] fix);
    // Bit 10 marks a valid syndrome. Low ten bits correct the systematic data.
    function [10:0] correction(input [4:0] s);
        begin
            case(s)
                0,1,2,4,8,16: correction=11'h400;
                5'h15: correction=11'h401;
                5'h1f: correction=11'h402;
                5'h0b: correction=11'h404;
                5'h16: correction=11'h408;
                5'h19: correction=11'h410;
                5'h07: correction=11'h420;
                5'h0e: correction=11'h440;
                5'h1c: correction=11'h480;
                5'h0d: correction=11'h500;
                5'h1a: correction=11'h600;
                default: correction=0;
            endcase
        end
    endfunction
    assign fix=correction(syndrome);
endmodule
`default_nettype wire
