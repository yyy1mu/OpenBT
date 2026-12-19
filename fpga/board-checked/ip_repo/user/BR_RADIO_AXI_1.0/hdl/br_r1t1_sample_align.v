`timescale 1ns/1ps
`default_nettype none
module br_r1t1_sample_align (
    input wire clk,rst_n,enable,time_valid,time_jump,
    input wire rx_i_valid,rx_q_valid,dac_i_valid,dac_q_valid,
    input wire [63:0] rx_tick,
    input wire [15:0] rx_i,rx_q,
    output wire sample_valid,tx_permit,fault,
    output wire [63:0] sample_tick,
    output wire [15:0] sample_i,sample_q,
    output wire fault_start,
    output wire [3:0] fault_detail
);
    wire active = rst_n && enable;
    wire rx = rx_i_valid && rx_q_valid;
    wire dac = dac_i_valid && dac_q_valid;
    reg previous_rx,previous_dac,rx_seen,dac_seen,rx_locked,dac_locked;
    reg pending,latched;
    reg [63:0] held_tick,next_rx_tick,cursor;
    reg [15:0] held_i,held_q;
    wire mismatch = (rx_i_valid != rx_q_valid) || (dac_i_valid != dac_q_valid);
    wire cadence_fault = (rx_seen && rx == previous_rx) || (dac_seen && dac == previous_dac);
    wire tick_fault = rx && rx_seen && rx_tick != next_rx_tick;
    wire fault_now = !time_valid || time_jump || mismatch || cadence_fault || tick_fault;
    assign fault = active && (latched || fault_now);
    assign fault_start = fault && !latched;
    assign fault_detail = {tick_fault,(dac_seen && dac == previous_dac),
                           (rx_seen && rx == previous_rx),mismatch};
    assign tx_permit = active && !fault && rx_locked && dac_locked;
    wire delivery_edge = dac && (rx || pending);
    assign sample_valid = tx_permit && delivery_edge;
    wire [63:0] selected_tick = rx ? rx_tick : held_tick;
    assign sample_tick = delivery_edge ? selected_tick : cursor;
    assign {sample_i,sample_q} = rx ? {rx_i,rx_q} : {held_i,held_q};
    always @(posedge clk) begin
        if (!active) begin
            previous_rx<=0; previous_dac<=0; rx_seen<=0; dac_seen<=0;
            rx_locked<=0; dac_locked<=0; pending<=0; latched<=0; cursor<=0;
        end else if (fault) begin
            pending<=0;latched<=1;
        end else begin
            previous_rx<=rx; previous_dac<=dac;
            pending<=rx && !dac;
            if (sample_valid) cursor<=selected_tick+64'd1;
            if (rx) begin
                rx_locked<=rx_seen;
                rx_seen<=1;
                next_rx_tick<=rx_tick+64'd1;
                if (!dac) {held_tick,held_i,held_q}<={rx_tick,rx_i,rx_q};
            end
            if (dac) begin
                dac_locked<=dac_seen;
                dac_seen<=1;
            end
        end
    end
endmodule
`default_nettype wire
