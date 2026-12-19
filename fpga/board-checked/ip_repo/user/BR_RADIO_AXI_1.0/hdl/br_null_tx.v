`timescale 1ns/1ps
`default_nettype none
// slot_tick is the scheduled POLL slot edge. sample_tick is in the DAC
// request timebase. flags are {SEQN, ARQN, FLOW} from the link context.
module br_null_tx #(parameter integer SLOT_SAMPLES=19200, STAGE_AHEAD=3, SPLIT_DEADLINE=0, PREPARED_JOB=0) (
    input wire clk,rst_n,cancel,request,sample_valid,tx_ready,
    input wire [63:0] sample_tick,slot_tick,sync_word,offered_start,offered_due,
    input wire [27:0] poll_tag,
    input wire [2:0] lt_addr,flags,
    input wire [7:0] uap,
    output wire valid,last,busy,current_bit,following_bit,
    output reg previous_bit,
    output reg [$clog2(SLOT_SAMPLES+625)-1:0] symbol_phase,
    output reg [63:0] start_tick,
    output reg [27:0] reply_tag
);
    localparam IDLE=0, ENCODE=1, ARMED=2, SEND=3;
    reg [1:0] state;
    reg [125:0] packet;
    reg [9:0] header;
    reg [7:0] hec;
    reg [6:0] whitening,symbol_index;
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
    assign following_bit=symbol_index==125 ? packet[0] : packet[1];
    assign valid=rst_n && !cancel && tx_ready && sample_valid &&
                 ((state==ARMED && due) || (state==SEND && sample_tick==next_tick));
    assign last=valid && symbol_index==125 && symbol_end;
    // A discarded sample may advance private data. The next request reloads it
    // in IDLE, while valid gates the physical output in the aborting cycle.
    wire shift_packet=symbol_end && ((state==SEND && sample_valid) ||
                                     (SLOT_SAMPLES<=625 && state==ARMED && valid));
    always @(posedge clk) begin
        if(state==IDLE)
            packet<={54'd0,{2{sync_word[63],~sync_word[63]}},sync_word,{2{~sync_word[0],sync_word[0]}}};
        else if(state==ENCODE)
            packet[125:72]<={{3{coded}},packet[125:75]};
        else if(shift_packet)
            packet<=packet>>1;
    end
    always @(posedge clk) if(sample_valid) next_tick<=sample_tick+1'b1;
    always @(posedge clk) begin
        if(!rst_n || cancel) state<=IDLE;
        else case(state)
            IDLE: if(request && lt_addr!=0 && poll_tag[1:0]==0 &&
                     request_timely) begin
                reply_tag<=next_slot; start_tick<=scheduled;
                previous_bit<=sync_word[0]; symbol_index<=0; symbol_phase<=0;
                header<={flags,4'b0000,lt_addr}; hec<=seed;
                whitening<={1'b1,next_slot[6:1]}; header_index<=0; state<=ENCODE;
            end
            ENCODE: if(!timely || (sample_valid && due)) state<=IDLE;
            else begin
                header<=header>>1;
                hec<=(hec>>1)^((header_index<10 && (hec[0]^plain)) ? 8'he5 : 8'h00);
                whitening<={whitening[5:0],1'b0}^(whitening[6] ? 7'h11 : 7'h00);
                header_index<=header_index+1'b1;
                if(header_index==17) state<=ARMED;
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
module br_null_deadline #(parameter integer SLOT_SAMPLES=19200) (
    input wire [63:0] deadline_tick,sample_tick,
    output wire timely
);
    localparam integer LOW=$clog2(SLOT_SAMPLES+1);
    localparam [LOW-1:0] LIMIT=SLOT_SAMPLES;
    wire [LOW:0] delta={1'b0,deadline_tick[LOW-1:0]}-{1'b0,sample_tick[LOW-1:0]};
    wire [63-LOW:0] previous_epoch=deadline_tick[63:LOW]-1'b1;
    wire same_epoch=deadline_tick[63:LOW]==sample_tick[63:LOW];
    wire prior_epoch=previous_epoch==sample_tick[63:LOW];
    assign timely=(delta[LOW] ? prior_epoch : same_epoch) && delta[LOW-1:0]<LIMIT;
endmodule
`default_nettype wire
