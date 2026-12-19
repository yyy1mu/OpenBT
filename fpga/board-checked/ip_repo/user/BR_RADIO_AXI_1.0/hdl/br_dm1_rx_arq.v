`timescale 1ns/1ps
`default_nettype none
module br_dm1_rx_arq (
    input wire clk,rst_n,live,permit,rx_open,
    input wire header_valid,crc_header,seqn,accepted,
    output wire duplicate,retained,accepted_once,next_payload_seqn,unresolved
);
    reg have_seqn,last_seqn,pending,pending_seqn;
    reg open,previous_ack,positive;
    wire header=rst_n && live && permit && !rx_open && open && header_valid;
    wire same=have_seqn && seqn==last_seqn;
    assign accepted_once=have_seqn;
    assign next_payload_seqn=!last_seqn;
    assign unresolved=pending || (header && crc_header && !same);
    assign duplicate=header && crc_header && same;
    assign retained=header && !crc_header && same && previous_ack;
    always @(posedge clk) begin
        if(!rst_n || !live || !permit) begin
            open<=0; pending<=0; previous_ack<=0; positive<=0;
            if(!rst_n || !live) have_seqn<=0;
        end else if(rx_open) begin
            open<=1; pending<=0;
            previous_ack<=positive;
            positive<=0;
        end else if(header) begin
            open<=0;
            pending<=crc_header && !same;
            pending_seqn<=seqn;
            positive<=duplicate || retained;
        end else if(pending && accepted) begin
            pending<=0; have_seqn<=1; last_seqn<=pending_seqn;
            positive<=1;
        end
    end
endmodule
`default_nettype wire
