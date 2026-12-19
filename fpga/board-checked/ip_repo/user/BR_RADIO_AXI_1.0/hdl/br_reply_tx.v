`timescale 1ns/1ps
`default_nettype none
// slot_tick is the scheduled POLL slot edge. sample_tick is in the DAC
// request timebase. flags are {SEQN, ARQN, FLOW} from the link context.
module br_reply_tx #(parameter integer SLOT_SAMPLES=19200, STAGE_AHEAD=3, SPLIT_DEADLINE=0, PREPARED_JOB=0, SEALED_DM1_TX=0) (
    input wire clk,rst_n,cancel,request,sample_valid,tx_ready,
    input wire [63:0] sample_tick,slot_tick,sync_word,offered_start,offered_due,
    input wire [27:0] poll_tag,
    input wire [2:0] lt_addr,flags,
    input wire [7:0] uap,
    input wire dm1_enable,dh1_enable,sealed_dm1,
    // Sealed DM1/DH1: header, length ciphertext octets, then four MIC octets (MSO first).
    input wire [255:0] acl_payload,
    output wire valid,last,busy,current_bit,following_bit,
    output reg previous_bit,
    output reg [$clog2(SLOT_SAMPLES+625)-1:0] symbol_phase,
    output reg [63:0] start_tick,
    output reg [27:0] reply_tag
);
    localparam IDLE=0, ENCODE=1, ARMED=2, SEND=3, PAYLOAD=4;
    reg [2:0] state;
    localparam integer GROUPS=SEALED_DM1_TX==1 ? 20 : 16;
    localparam integer PACKET_BITS=126+15*GROUPS;
    reg [PACKET_BITS-1:0] packet;
    reg [8:0] symbol_index,last_symbol;
    reg has_payload,is_dh1;
    reg [6:0] whitening;
    reg [255:0] payload;
    reg [15:0] crc;
    reg [8:0] data_bits;
    reg [$clog2(GROUPS*15+1)-1:0] bit_index;
    reg [3:0] fec_index;
    reg [$clog2(GROUPS)-1:0] group_index;
    reg [4:0] parity;
    wire information=bit_index<data_bits;
    wire in_frame=bit_index<data_bits+9'd16;
    wire payload_plain=information ? payload[0] : in_frame && crc[0];
    wire whitened=payload_plain^whitening[6];
    wire payload_bit=(is_dh1 || fec_index<10) ? whitened : parity[4];
    wire [4:0] length=acl_payload[7:3];
    wire [1:0] llid=acl_payload[1:0];
    wire valid_dm1=llid!=0 && length<=17;
    wire valid_dh1=!dm1_enable && (llid==1 || llid==2) && length<=27;
    wire permitted=(!sealed_dm1 || (SEALED_DM1_TX==1 && (dh1_enable || dm1_enable))) &&
                   (dh1_enable ? valid_dh1 : !dm1_enable || valid_dm1);
    wire [3:0] packet_type=dh1_enable ? 4'h4 : dm1_enable ? 4'h3 : 4'h0;
    reg [9:0] header;
    reg [7:0] hec;
    reg [4:0] header_index;
    reg [63:0] next_tick;
    wire [7:0] seed;
    genvar k;
    generate for(k=0;k<8;k=k+1) begin: reverse_uap
        assign seed[k]=uap[7-k];
    end endgenerate
    wire plain=header_index<10 ? header[0] : hec[0];
    wire coded=plain^whitening[6];
    wire [27:0] next_slot=poll_tag+28'd2;
    wire [63:0] scheduled=PREPARED_JOB ? offered_start : slot_tick+SLOT_SAMPLES;
    wire [63:0] request_due=PREPARED_JOB ? offered_due : scheduled-STAGE_AHEAD;
    wire [63:0] due_tick;
    generate if(PREPARED_JOB) begin : prepared_window
        reg [63:0] active_due;
        always @(posedge clk) if(state==IDLE) active_due<=offered_due;
        assign due_tick=active_due;
    end else begin : derive_window
        assign due_tick=start_tick-STAGE_AHEAD;
    end endgenerate
    wire due=sample_tick==due_tick;
    wire timely,request_timely;
    generate if(SPLIT_DEADLINE) begin : split_deadline
        br_null_deadline #(.SLOT_SAMPLES(SLOT_SAMPLES)) active_window(
            .deadline_tick(due_tick),.sample_tick(sample_tick),.timely(timely));
        br_null_deadline #(.SLOT_SAMPLES(SLOT_SAMPLES)) request_window(
            .deadline_tick(request_due),.sample_tick(sample_tick),.timely(request_timely));
    end else begin : direct_deadline
        assign timely=due_tick-sample_tick<SLOT_SAMPLES;
        assign request_timely=request_due-sample_tick<SLOT_SAMPLES;
    end endgenerate
    wire [$clog2(SLOT_SAMPLES+625)-1:0] advanced=symbol_phase+625;
    wire symbol_end=advanced>=SLOT_SAMPLES;
    assign busy=state!=IDLE;
    assign current_bit=packet[0];
    assign following_bit=symbol_index==last_symbol ? packet[0] : packet[1];
    assign valid=rst_n && !cancel && tx_ready && sample_valid &&
                 ((state==ARMED && due) || (state==SEND && sample_tick==next_tick));
    assign last=valid && symbol_index==last_symbol && symbol_end;
    // A discarded sample may advance private data. The next request reloads it
    // in IDLE, while valid gates the physical output in the aborting cycle.
    wire shift_packet=symbol_end && ((state==SEND && sample_valid) ||
                                     (SLOT_SAMPLES<=625 && state==ARMED && valid));
    always @(posedge clk) begin
        if(state==IDLE)
            packet<={{(PACKET_BITS-72){1'b0}},{2{sync_word[63],~sync_word[63]}},sync_word,{2{~sync_word[0],sync_word[0]}}};
        else if(state==ENCODE)
            packet[125:72]<={{3{coded}},packet[125:75]};
        else if(state==PAYLOAD)
            packet[PACKET_BITS-1:126]<={payload_bit,packet[PACKET_BITS-1:127]};
        else if(shift_packet)
            packet<=packet>>1;
    end
    always @(posedge clk) if(sample_valid) next_tick<=sample_tick+1'b1;
    always @(posedge clk) begin
        if(!rst_n || cancel) state<=IDLE;
        else case(state)
            IDLE: if(request && permitted && lt_addr!=0 && poll_tag[1:0]==0 &&
                     request_timely) begin
                reply_tag<=next_slot; start_tick<=scheduled;
                previous_bit<=sync_word[0]; symbol_index<=0; symbol_phase<=0;
                header<={flags,packet_type,lt_addr}; hec<=seed;
                has_payload<=dm1_enable || dh1_enable; is_dh1<=dh1_enable;
                last_symbol<=dh1_enable ? (sealed_dm1 ? 9'd181 : 9'd149)+{1'b0,length,3'b0} : 9'd125;
                payload<=acl_payload; crc<={seed,8'd0};
                data_bits<={length,3'b0}+(sealed_dm1 ? 9'd40 : 9'd8);
                bit_index<=0; fec_index<=0; group_index<=0; parity<=0;
                whitening<={1'b1,next_slot[6:1]}; header_index<=0; state<=ENCODE;
            end
            ENCODE: if(!timely || (sample_valid && due)) state<=IDLE;
            else begin
                header<=header>>1;
                hec<=(hec>>1)^((header_index<10 && (hec[0]^plain)) ? 8'he5 : 8'h00);
                whitening<={whitening[5:0],1'b0}^(whitening[6] ? 7'h11 : 7'h00);
                header_index<=header_index+1'b1;
                if(header_index==17) state<=has_payload ? PAYLOAD : ARMED;
            end
            PAYLOAD: if(!timely || (sample_valid && due)) state<=IDLE;
            else begin
                // Fill the storage bank; last_symbol excludes unused groups and DH1 bypasses parity.
                if(!is_dh1 && fec_index==0 && in_frame) last_symbol<=last_symbol+9'd15;
                if(is_dh1 || fec_index<10) begin
                    bit_index<=bit_index+1'b1;
                    payload<=payload>>1;
                    crc<=(crc>>1)^((information && (crc[0]^payload[0])) ? 16'h8408 : 16'd0);
                    whitening<={whitening[5:0],1'b0}^(whitening[6] ? 7'h11 : 7'h00);
                    parity<={parity[3:0],1'b0}^((parity[4]^whitened) ? 5'h15 : 5'h00);
                end else parity<={parity[3:0],1'b0};
                if(fec_index==14) begin
                    fec_index<=0;
                    group_index<=group_index+1'b1;
                    if(group_index==GROUPS-1) state<=ARMED;
                end else fec_index<=fec_index+1'b1;
            end
            ARMED,SEND: if(valid) begin
                state<=last ? IDLE : SEND;
                symbol_phase<=symbol_end ? advanced-SLOT_SAMPLES : advanced;
                if(symbol_end) begin
                    symbol_index<=symbol_index+1'b1;
                    previous_bit<=packet[0];
                end
            end else if((state==ARMED && (!timely || (sample_valid && due))) ||
                        (state==SEND && (!tx_ready || (sample_valid && sample_tick!=next_tick)))) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
`default_nettype wire
