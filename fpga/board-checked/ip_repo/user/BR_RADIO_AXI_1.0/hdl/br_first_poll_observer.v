`timescale 1ns/1ps
`default_nettype none
module br_first_poll_observer (
    input wire clk,rst_n,enable,page_verified,second_id_drained,waiting,expired,
    input wire rx_slot,rx_missed,window_open,
    input wire [1:0] locks,
    input wire candidate,
    input wire [2:0] header_diag,
    input wire decoded,outside,accepted,
    output reg [15:0] diag
);
    reg was_enabled,was_open;
    // Loss itself closes the window. Qualify the synchronized lock pins with the preceding cycle.
    wire [11:0] events={accepted,outside,decoded,header_diag,candidate,
                        was_open && !locks[1],was_open && !locks[0],window_open,rx_missed,rx_slot};
    always @(posedge clk) begin
        was_enabled<=rst_n && enable;
        was_open<=rst_n && enable && waiting && window_open && !page_verified;
        if(!rst_n) diag<=0;
        else if(enable && page_verified) diag<=16'h0001;
        else if(enable && !was_enabled) diag<=0;
        else if(enable && diag[0] && !diag[13] && !diag[14]) begin
            if(second_id_drained) diag[1]<=1;
            if(diag[1] && waiting) diag[13:2]<=diag[13:2] | events;
            if(diag[1] && expired) diag[14]<=1;
        end
    end
endmodule
`default_nettype wire
