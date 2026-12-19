`timescale 1ns/1ps
`default_nettype none
module br_connection_channel (
    input wire clk, live, start, adaptive,
    input wire [27:0] address,packet_clock,
    input wire [2:0] central_slots,
    input wire [79:0] channel_map,
    output wire busy,
    output reg result_valid,result_error,
    output reg [27:0] result_tag,
    output reg [6:0] channel
);
    // In a Peripheral reply CLK1 is set, so subtracting the packet length cannot borrow across bit 2.
    wire [25:0] reply_pair=packet_clock[27:2]-{24'd0,central_slots[2:1]};
    wire [27:0] exchange_clock=adaptive && packet_clock[1] ?
        {reply_pair,~central_slots[0],packet_clock[0]} : packet_clock;
    wire [4:0] a = address[27:23] ^ exchange_clock[25:21];
    wire [4:0] x_plus_a = exchange_clock[6:2] + a;
    wire [4:0] c = {address[8],address[6],address[4],address[2],address[0]} ^ exchange_clock[20:16];
    wire [6:0] address_e = {address[13],address[11],address[9],address[7],address[5],address[3],address[1]};

    reg [4:0] word_in;
    reg [13:0] controls;
    wire [4:0] high_swaps,low_swaps;
    br_perm5 perm(.high_in(word_in),.low_in(word_in),.controls(controls),.high_swaps(high_swaps),.low_swaps(low_swaps));

    localparam IDLE=3'd0, HIGH=3'd1, LOW=3'd2, COUNT=3'd3, REDUCE=3'd4, REMAP=3'd5;
    reg [2:0] state;
    assign busy=state!=IDLE;
    reg use_map;
    reg [78:0] mask;
    reg [6:0] used_count, cursor, rank_left;
    reg [25:0] dividend, addend;
    reg [4:0] bits_left;
    reg [6:0] basic_rem, afh_rem;
    wire [7:0] basic_trial={basic_rem,dividend[25]};
    wire [7:0] afh_trial={afh_rem,dividend[25]};
    wire [7:0] basic_next=basic_trial>=79 ? basic_trial-8'd79 : basic_trial;
    wire [7:0] afh_next=afh_trial>=used_count ? afh_trial-used_count : afh_trial;
    wire [7:0] doubled={basic_next[6:0],1'b0};
    wire [6:0] basic_channel=doubled>=79 ? doubled-8'd79 : doubled;
    wire [6:0] counted=used_count+mask[cursor];
    wire illegal_length=central_slots!=1 && central_slots!=3 && central_slots!=5;
    always @(posedge clk) begin
        if(!live) begin
            state<=IDLE; result_valid<=0; result_error<=0; result_tag<=0; channel<=0;
        end else case(state)
            IDLE: if(start) begin
                result_tag<=packet_clock;
                result_error<=0;
                result_valid<=0;
                if(packet_clock[0] || (adaptive && (channel_map[79] || illegal_length))) begin
                    result_valid<=1; result_error<=1;
                end else begin
                    use_map<=adaptive; mask<=channel_map[78:0]; cursor<=0; used_count<=0;
                    word_in<=x_plus_a ^ {1'b0,address[22:19]};
                    controls<={(c ^ {5{exchange_clock[1]}}),(address[18:10] ^ exchange_clock[15:7])};
                    addend<={1'b0,exchange_clock[27:7],4'b0}+address_e+{exchange_clock[1],5'b0};
                    state<=HIGH;
                end
            end
            HIGH: begin word_in<=high_swaps; state<=LOW; end
            LOW: begin
                dividend<=addend+low_swaps;
                basic_rem<=0; afh_rem<=0; bits_left<=26;
                state<=use_map ? COUNT : REDUCE;
            end
            COUNT: begin
                used_count<=counted;
                cursor<=cursor+1'b1;
                if(cursor==78) begin
                    if(counted<20) begin state<=IDLE; result_valid<=1; result_error<=1; end
                    else state<=REDUCE;
                end
            end
            REDUCE: begin
                dividend<={dividend[24:0],1'b0}; basic_rem<=basic_next[6:0]; afh_rem<=afh_next[6:0];
                bits_left<=bits_left-1'b1;
                if(bits_left==1) begin
                    if(!use_map || mask[basic_channel]) begin
                        channel<=basic_channel; result_valid<=1; state<=IDLE;
                    end else begin
                        cursor<=0; rank_left<=afh_next[6:0]; state<=REMAP;
                    end
                end
            end
            REMAP: begin
                if(mask[cursor]) begin
                    if(rank_left==0) begin channel<=cursor; result_valid<=1; state<=IDLE; end
                    else rank_left<=rank_left-1'b1;
                end
                cursor<=cursor==78 ? 7'd1 : cursor+7'd2;
            end
            default: begin state<=IDLE; result_valid<=0; end
        endcase
    end
endmodule
module br_perm5(input wire [4:0] high_in,low_in, input wire [13:0] controls,
    output reg [4:0] high_swaps,low_swaps);
    function [4:0] swap_if;
        input [4:0] word_in;
        input active;
        input integer left, right;
        begin
            swap_if = word_in;
            if (active) begin
                swap_if[left] = word_in[right];
                swap_if[right] = word_in[left];
            end
        end
    endfunction
    always @* begin
        high_swaps = swap_if(high_in,controls[13],1,2);
        high_swaps = swap_if(high_swaps,controls[12],0,3);
        high_swaps = swap_if(high_swaps,controls[11],1,3);
        high_swaps = swap_if(high_swaps,controls[10],2,4);
        high_swaps = swap_if(high_swaps,controls[9],0,3);
        high_swaps = swap_if(high_swaps,controls[8],1,4);
        high_swaps = swap_if(high_swaps,controls[7],3,4);
    end
    always @* begin
        low_swaps = swap_if(low_in,controls[6],0,2);
        low_swaps = swap_if(low_swaps,controls[5],1,3);
        low_swaps = swap_if(low_swaps,controls[4],0,4);
        low_swaps = swap_if(low_swaps,controls[3],3,4);
        low_swaps = swap_if(low_swaps,controls[2],1,2);
        low_swaps = swap_if(low_swaps,controls[1],2,3);
        low_swaps = swap_if(low_swaps,controls[0],0,1);
    end
endmodule
`default_nettype wire
