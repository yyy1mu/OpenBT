`timescale 1ns/1ps
`default_nettype none
module br_window_tuner #(
    parameter integer SAMPLE_HZ=30720000, GUARD_SAMPLES=615, DUAL_TUNE=0, GRANT_LOOKAHEAD=0
) (
    input wire clk, rst_n, enable, profiles_ready, locks_ok, sample_valid,
    input wire tune,
    input wire [6:0] channel,
    output wire [3:0] ctrl_in,
    output reg [6:0] active_channel,
    output reg [23:0] phase_step,
    output wire rf_ready,
    input wire connection_owner, connection_tune,
    input wire [6:0] connection_channel,
    output wire scan_ready, connection_ready,
    input wire next_tune, next_connection_tune,
    input wire [6:0] next_channel, next_connection_channel
);
    // CTRL_IN[3:1] selects the same preloaded window in both synthesizers.
    function [2:0] nearest_slot(input [6:0] ch);
        begin
            if(ch<13) nearest_slot=0;
            else if(ch<26) nearest_slot=1;
            else if(ch<39) nearest_slot=2;
            else if(ch<52) nearest_slot=3;
            else if(ch<65) nearest_slot=4;
            else nearest_slot=5;
        end
    endfunction
    function covers(input [2:0] slot_number,input [6:0] ch);
        begin case(slot_number)
            0: covers=ch<=13;
            1: covers=ch>=12 && ch<=26;
            2: covers=ch>=25 && ch<=39;
            3: covers=ch>=38 && ch<=52;
            4: covers=ch>=51 && ch<=65;
            5: covers=ch>=64 && ch<=78;
            default: covers=0;
        endcase end
    endfunction
    function [6:0] center(input [2:0] slot_number);
        begin case(slot_number)
            0: center=6; 1: center=19; 2: center=32;
            3: center=45; 4: center=58; 5: center=71;
            default: center=0;
        endcase end
    endfunction

    reg selected,pending;
    reg [2:0] active_slot=3'd7, pending_slot;
    reg [6:0] pending_channel;
    wire enabled=rst_n && enable && profiles_ready;
    wire use_connection=DUAL_TUNE && connection_owner;
    wire request=use_connection ? connection_tune : tune;
    wire [6:0] target=use_connection ? connection_channel : channel;
    wire invalid=request && target>78;
    wire new_target=request && (pending ? target!=pending_channel : !selected || target!=active_channel);
    wire apply=pending && !new_target;
    wire [6:0] pending_center=center(pending_slot);
    // A covered channel is always within +/-7 MHz, so the low four bits
    // of the difference are its complete two's-complement MHz offset.
    wire [3:0] if_index=pending_channel[3:0]-pending_center[3:0];
    wire [23:0] steps[0:15];
    genvar i;
    generate for(i=0;i<16;i=i+1) begin : if_table
        localparam integer MAG=i<8 ? i : 16-i;
        localparam [63:0] WORD=(64'd16777216*1000000*MAG+SAMPLE_HZ/2)/SAMPLE_HZ;
        assign steps[i]=i<8 ? WORD[23:0] : -WORD[23:0];
    end endgenerate
    always @(posedge clk) begin
        if(!enabled || invalid) begin
            pending<=0; selected<=0; active_slot<=3'd7; phase_step<=0; active_channel<=0;
        end else if(new_target) begin
            pending<=1; pending_channel<=target;
            pending_slot<=selected && covers(active_slot,target) ? active_slot : nearest_slot(target);
        end else if(apply) begin
            pending<=0;selected<=1;active_slot<=pending_slot;active_channel<=pending_channel;
            phase_step<=steps[if_index];
        end
    end
    localparam integer GW=GUARD_SAMPLES>1 ? $clog2(GUARD_SAMPLES) : 1;
    reg [GW-1:0] guard_count;
    reg settled;
    always @(posedge clk) begin
        if(!enabled || !selected || !locks_ok || invalid || (apply && active_slot!=pending_slot)) begin
            guard_count<=0;settled<=0;
        end else if(sample_valid && !settled && GUARD_SAMPLES>0) begin
            if(guard_count==GUARD_SAMPLES-1) settled<=1;
            else guard_count<=guard_count+1'b1;
        end
    end
    assign ctrl_in={active_slot,1'b0};
    wire stable=enabled && selected && locks_ok && settled && !pending;
    // Only channels 0..78 can become active. Compare both clients before selecting the live grant.
    (* keep = "true" *) wire scan_match, connection_match;
    generate if(GRANT_LOOKAHEAD) begin : precompare
        wire [6:0] active_after=!enabled || invalid ? 7'd0 : apply ? pending_channel : active_channel;
        reg scan_match_q, connection_match_q;
        always @(posedge clk) begin
            scan_match_q<=!next_tune || next_channel==active_after;
            connection_match_q<=!next_connection_tune || next_connection_channel==active_after;
        end
        assign scan_match=scan_match_q;
        assign connection_match=connection_match_q;
    end else begin : live_match
        assign scan_match=!tune || channel==active_channel;
        assign connection_match=!connection_tune || connection_channel==active_channel;
    end endgenerate
    assign scan_ready=stable && scan_match;
    generate if(DUAL_TUNE) begin : dual_ready
        assign connection_ready=stable && connection_match;
        assign rf_ready=connection_owner ? connection_ready : scan_ready;
    end else begin : single_ready
        assign connection_ready=1'b0;
        assign rf_ready=scan_ready;
    end endgenerate
endmodule
`default_nettype wire
