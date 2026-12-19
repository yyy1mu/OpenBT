`timescale 1ns/1ps
`default_nettype none
// tx_clk27_2 and phase describe the scheduled first symbol. The scheduler
// pulses start on its sample strobe and cancels a job if the window changes.
module br_fhs_tx #(parameter integer SLOT_SAMPLES=19200) (
    input wire clk,rst_n,request,cancel,start,sample_valid,sample_gap,tx_ready,
    input wire inquiry,eir,
    input wire [1:0] sr,
    input wire [2:0] lt_addr,
    input wire [4:0] phase,
    input wire [23:0] local_cod,local_nap_uap,
    input wire [25:0] tx_clk27_2,
    input wire [7:0] peer_uap,
    input wire [63:0] local_dac,peer_dac,
    output wire busy,prepared,valid,last,current_bit,following_bit,
    output reg previous_bit,
    output reg [$clog2(SLOT_SAMPLES+625)-1:0] symbol_phase
);
    localparam IDLE=0, HEADER=1, DATA=2, ARMED=3, SEND=4;
    reg [2:0] state;
    reg [365:0] packet;
    reg [143:0] payload;
    reg [9:0] header;
    reg [7:0] hec;
    reg [15:0] crc;
    reg [6:0] whitening;
    reg [4:0] parity;
    reg [3:0] fec_index,group_index;
    reg [7:0] bit_index;
    reg [8:0] symbol_index;
    wire [63:0] access_word=inquiry ? 64'h4e7a2cce331a3ae2 : peer_dac;
    wire [7:0] seed;
    genvar k;
    generate for(k=0;k<8;k=k+1) begin : reverse_uap
        assign seed[k]=inquiry ? 1'b0 : peer_uap[7-k];
    end endgenerate
    wire allowed=local_cod[1:0]==0 && sr!=3 && (inquiry ? lt_addr==0 : lt_addr!=0 && !eir);
    wire header_plain=bit_index<10 ? header[0] : hec[0];
    wire data_plain=bit_index<144 ? payload[0] : crc[0];
    wire coded=(state==HEADER ? header_plain : data_plain)^whitening[6];
    wire [6:0] next_whitening={whitening[5:0],1'b0}^(whitening[6] ? 7'h11 : 7'd0);
    wire [$clog2(SLOT_SAMPLES+625)-1:0] advanced=symbol_phase+625;
    wire symbol_end=advanced>=SLOT_SAMPLES;
    wire enabled=rst_n && !cancel && !sample_gap;
    assign busy=state!=IDLE;
    assign prepared=enabled && state==ARMED;
    assign valid=enabled && sample_valid && tx_ready &&
                 ((state==ARMED && start) || (state==SEND && !start));
    assign last=valid && symbol_index==365 && symbol_end;
    assign current_bit=packet[0];
    assign following_bit=symbol_index==365 ? packet[0] : packet[1];

    // Aborting may shift private data. The next job rewrites it before ARMED.
    wire shift_packet=symbol_end && ((state==SEND && sample_valid) ||
                                     (SLOT_SAMPLES<=625 && state==ARMED && valid));
    always @(posedge clk) begin
        if(state==IDLE)
            packet[71:0]<={{2{access_word[63],~access_word[63]}},access_word,{2{~access_word[0],access_word[0]}}};
        else if(state==HEADER)
            packet[125:72]<={{3{coded}},packet[125:75]};
        else if(state==DATA)
            packet[365:126]<={fec_index<10 ? coded : parity[4],packet[365:127]};
        else if(shift_packet)
            packet<=packet>>1;
    end
    always @(posedge clk) begin
        if(!enabled || (start && (state!=ARMED || !sample_valid || !tx_ready))) state<=IDLE;
        else case(state)
            IDLE: if(request && allowed) begin
                payload<={3'd0,tx_clk27_2,lt_addr,local_cod,local_nap_uap,2'b10,sr,1'b0,eir,local_dac[57:0]};
                header<=10'h010; hec<=seed; crc<={seed,8'd0}; whitening<={2'b11,phase};
                parity<=0; bit_index<=0; fec_index<=0; group_index<=0;
                symbol_index<=0; symbol_phase<=0; previous_bit<=access_word[0];
                state<=HEADER;
            end
            HEADER: begin
                header<=header>>1;
                hec<=(hec>>1)^((bit_index<10 && (hec[0]^header[0])) ? 8'he5 : 8'd0);
                whitening<=next_whitening;
                bit_index<=bit_index+1'b1;
                if(bit_index==17) begin bit_index<=0; state<=DATA; end
            end
            DATA: begin
                if(fec_index<10) begin
                    payload<=payload>>1;
                    crc<=(crc>>1)^((bit_index<144 && (crc[0]^payload[0])) ? 16'h8408 : 16'd0);
                    whitening<=next_whitening;
                    parity<={parity[3:0],1'b0}^((parity[4]^coded) ? 5'h15 : 5'd0);
                    bit_index<=bit_index+1'b1;
                end else parity<={parity[3:0],1'b0};
                if(fec_index==14) begin
                    fec_index<=0; group_index<=group_index+1'b1;
                    if(group_index==15) state<=ARMED;
                end else fec_index<=fec_index+1'b1;
            end
            ARMED,SEND: if(valid) begin
                state<=last ? IDLE : SEND;
                symbol_phase<=symbol_end ? advanced-SLOT_SAMPLES : advanced;
                if(symbol_end) begin previous_bit<=current_bit; symbol_index<=symbol_index+1'b1; end
            end else if(state==SEND && !tx_ready) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
`default_nettype wire
