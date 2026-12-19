`timescale 1ns/1ps
`default_nettype none
module br_sealed_rx_gate #(parameter integer SLOT_SAMPLES=19200, REPLY_GUARD=352) (
    input wire clk,rst_n,live,permit,
    input wire [31:0] epoch,
    input wire [2:0] lt_addr,
    input wire initial_seqn,open_slot,
    input wire [27:0] slot_tag,
    input wire [63:0] slot_tick,sample_tick,
    input wire header_valid,crc_ok,rx_seqn,
    input wire [256:0] rx_data,
    input wire offer_ready,
    output wire offer,pending,
    output reg [31:0] ticket,
    output wire candidate_seqn,
    output wire [256:0] candidate_data,
    input wire verdict_valid,mic_ok,reply_ready,
    input wire [31:0] verdict_ticket,
    output wire reply,ack,commit,duplicate,aborted,exhausted,
    output reg next_seqn
);
    localparam IDLE=0, HEADER=1, BODY=2, OFFER=3, WAIT_MIC=4, REPEAT=5;
    reg [2:0] state;
    reg started,armed,have_slot,have_record,header_seqn;
    reg [31:0] session;
    reg [2:0] member;
    reg [27:0] tag;
    reg [63:0] deadline;
    reg [256:0] candidate,authenticated;
    wire timely;
    br_null_deadline #(.SLOT_SAMPLES(SLOT_SAMPLES)) cutoff(
        .deadline_tick(deadline),.sample_tick(sample_tick),.timely(timely));
    wire session_ok=armed && live && session==epoch && member==lt_addr;
    wire [27:0] advance=slot_tag-tag;
    wire fresh=!have_slot || (!advance[27] && |advance);
    wire current=rst_n && session_ok && permit && !open_slot && tag==slot_tag && timely;
    wire format_ok=rx_data[1:0]!=0 && (rx_data[256] ?
        rx_data[1:0]!=3 && rx_data[7:3]<=27 : rx_data[7:3]<=17);
    wire verdict=verdict_valid && verdict_ticket==ticket;
    wire decided=state==REPEAT || (state==WAIT_MIC && verdict);
    // FLOW is not part of CCM AAD. The decoder zeroes bytes after the MIC.
    wire identical={candidate[256:3],candidate[1:0]}=={authenticated[256:3],authenticated[1:0]};
    assign exhausted=&ticket;
    assign offer=current && state==OFFER;
    assign candidate_seqn=offer && header_seqn;
    assign candidate_data=offer ? candidate : 257'd0;
    assign pending=state==OFFER || state==WAIT_MIC;
    assign reply=current && decided && reply_ready;
    assign duplicate=reply && state==REPEAT && have_record && identical;
    assign commit=reply && state==WAIT_MIC && mic_ok;
    assign ack=commit || duplicate;
    assign aborted=rst_n && state==WAIT_MIC && (!current || (verdict && !reply_ready));

    always @(posedge clk) begin
        if(!rst_n || !session_ok || state==IDLE) candidate<=0;
        else if(state==BODY) candidate<=rx_data;
    end

    // Ticket lifetime spans sessions. Reset must also flush the verdict transport.
    always @(posedge clk) begin
        if(!rst_n) ticket<=0;
        else if(current && state==BODY && crc_ok && format_ok && rx_seqn==header_seqn &&
                rx_seqn==next_seqn && !exhausted) ticket<=ticket+1'b1;
    end
    always @(posedge clk) begin
        if(!rst_n || !live) begin
            started<=0;armed<=0;state<=IDLE;have_slot<=0;have_record<=0;
            next_seqn<=0;authenticated<=0;
        end else if(!started) begin
            started<=1;armed<=epoch!=0 && lt_addr!=0;
            session<=epoch;member<=lt_addr;next_seqn<=initial_seqn;
        end else if(!session_ok) begin
            armed<=0;state<=IDLE;have_record<=0;authenticated<=0;
        end else if(!permit) state<=IDLE;
        else if(open_slot) begin
            state<=IDLE;
            if(fresh && slot_tag[1:0]==0) begin
                tag<=slot_tag;have_slot<=1;state<=HEADER;
                deadline<=slot_tick+(SLOT_SAMPLES-REPLY_GUARD);
            end
        end else if(!current) state<=IDLE;
        else case(state)
            HEADER: if(header_valid) begin header_seqn<=rx_seqn;state<=BODY;end
            BODY: if(crc_ok) begin
                state<=IDLE;
                if(format_ok && header_seqn==rx_seqn) begin
                    if(rx_seqn!=next_seqn) state<=REPEAT;
                    else if(!exhausted) state<=OFFER;
                end
            end
            OFFER: if(offer_ready) state<=WAIT_MIC;
            WAIT_MIC: if(verdict) begin
                state<=IDLE;
                if(commit) begin
                    authenticated<=candidate;have_record<=1;next_seqn<=!next_seqn;
                end
            end
            default: state<=IDLE;
        endcase
    end
endmodule
`default_nettype wire
