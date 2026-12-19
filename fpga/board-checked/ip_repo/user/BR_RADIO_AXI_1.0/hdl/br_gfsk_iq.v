`timescale 1ns/1ps
`default_nettype none
// Bluetooth BR: BT=0.5, modulation index 0.32, one symbol per microsecond.
module br_gfsk_iq #(parameter integer SLOT_SAMPLES=31250,
    PHASE_WIDTH=$clog2(SLOT_SAMPLES+625), STAGE_STEP=0, TABLE_QUANTIZER=0, DEFER_PHASE_COMMIT=0, COMPACT_STEP=0) (
    input wire clk, reset_phase, valid, previous_bit, current_bit, following_bit,
    input wire [PHASE_WIDTH-1:0] symbol_phase,
    output wire signed [15:0] i_out, q_out
);
    localparam [63:0] STEP=(64'd1677721600+SLOT_SAMPLES/2)/SLOT_SAMPLES;
    // Gaussian tails at the midpoint of each of 64 bins. Each entry is
    // twice the nominal phase step times Q((bin+0.5)/(64*sigma)).
    function [23:0] transition;
        input [5:0] bin;
        begin case(bin)
            6'd0: transition=(STEP*63995+32768)>>16;
            6'd1: transition=(STEP*60917+32768)>>16;
            6'd2: transition=(STEP*57856+32768)>>16;
            6'd3: transition=(STEP*54822+32768)>>16;
            6'd4: transition=(STEP*51823+32768)>>16;
            6'd5: transition=(STEP*48872+32768)>>16;
            6'd6: transition=(STEP*45976+32768)>>16;
            6'd7: transition=(STEP*43145+32768)>>16;
            6'd8: transition=(STEP*40387+32768)>>16;
            6'd9: transition=(STEP*37709+32768)>>16;
            6'd10: transition=(STEP*35118+32768)>>16;
            6'd11: transition=(STEP*32620+32768)>>16;
            6'd12: transition=(STEP*30220+32768)>>16;
            6'd13: transition=(STEP*27922+32768)>>16;
            6'd14: transition=(STEP*25729+32768)>>16;
            6'd15: transition=(STEP*23644+32768)>>16;
            6'd16: transition=(STEP*21668+32768)>>16;
            6'd17: transition=(STEP*19803+32768)>>16;
            6'd18: transition=(STEP*18047+32768)>>16;
            6'd19: transition=(STEP*16401+32768)>>16;
            6'd20: transition=(STEP*14863+32768)>>16;
            6'd21: transition=(STEP*13430+32768)>>16;
            6'd22: transition=(STEP*12101+32768)>>16;
            6'd23: transition=(STEP*10871+32768)>>16;
            6'd24: transition=(STEP*9738+32768)>>16;
            6'd25: transition=(STEP*8698+32768)>>16;
            6'd26: transition=(STEP*7745+32768)>>16;
            6'd27: transition=(STEP*6877+32768)>>16;
            6'd28: transition=(STEP*6087+32768)>>16;
            6'd29: transition=(STEP*5373+32768)>>16;
            6'd30: transition=(STEP*4727+32768)>>16;
            6'd31: transition=(STEP*4147+32768)>>16;
            6'd32: transition=(STEP*3627+32768)>>16;
            6'd33: transition=(STEP*3162+32768)>>16;
            6'd34: transition=(STEP*2749+32768)>>16;
            6'd35: transition=(STEP*2382+32768)>>16;
            6'd36: transition=(STEP*2057+32768)>>16;
            6'd37: transition=(STEP*1772+32768)>>16;
            6'd38: transition=(STEP*1521+32768)>>16;
            6'd39: transition=(STEP*1302+32768)>>16;
            6'd40: transition=(STEP*1111+32768)>>16;
            6'd41: transition=(STEP*944+32768)>>16;
            6'd42: transition=(STEP*801+32768)>>16;
            6'd43: transition=(STEP*677+32768)>>16;
            6'd44: transition=(STEP*570+32768)>>16;
            6'd45: transition=(STEP*479+32768)>>16;
            6'd46: transition=(STEP*401+32768)>>16;
            6'd47: transition=(STEP*334+32768)>>16;
            6'd48: transition=(STEP*278+32768)>>16;
            6'd49: transition=(STEP*230+32768)>>16;
            6'd50: transition=(STEP*190+32768)>>16;
            6'd51: transition=(STEP*157+32768)>>16;
            6'd52: transition=(STEP*129+32768)>>16;
            6'd53: transition=(STEP*105+32768)>>16;
            6'd54: transition=(STEP*86+32768)>>16;
            6'd55: transition=(STEP*70+32768)>>16;
            6'd56: transition=(STEP*57+32768)>>16;
            6'd57: transition=(STEP*46+32768)>>16;
            6'd58: transition=(STEP*37+32768)>>16;
            6'd59: transition=(STEP*30+32768)>>16;
            6'd60: transition=(STEP*24+32768)>>16;
            6'd61: transition=(STEP*19+32768)>>16;
            6'd62: transition=(STEP*15+32768)>>16;
            6'd63: transition=(STEP*12+32768)>>16;
        endcase end
    endfunction
    // Constant reciprocal, sufficient fractional bits for both sample rates.
    localparam integer RECIP=((1<<24)+SLOT_SAMPLES/2)/SLOT_SAMPLES;
    wire [31:0] midpoint_bin=((symbol_phase+312)*RECIP)>>18;
    wire [5:0] bin=midpoint_bin>=64 ? 6'd63 : midpoint_bin[5:0];
    function [23:0] phase_delta;
        input [5:0] index;
        input prev_bit, bit_value, next_bit;
        reg [23:0] magnitude;
        begin
            magnitude=STEP[23:0] - (prev_bit!=bit_value ? transition(index) : 24'd0)
                - (next_bit!=bit_value ? transition(~index) : 24'd0);
            phase_delta=bit_value ? magnitude : -magnitude;
        end
    endfunction
    wire [23:0] delta;
    generate if(COMPACT_STEP && PHASE_WIDTH==15 && (SLOT_SAMPLES==19200 || SLOT_SAMPLES==31250)) begin : compact_rom
        (* rom_style="distributed" *) reg [7:0] thresholds [0:255];
        (* rom_style="block" *) reg [35:0] steps [0:2047];
        reg [35:0] step_pair;
        reg select_next;
        wire [7:0] bucket=symbol_phase[14:7];
        wire [17:0] step=select_next ? step_pair[35:18] : step_pair[17:0];
        reg [17:0] lower_step,upper_step;
        integer k,b,base,upper,lo,hi,boundary;
        initial begin
            for(k=0;k<256;k=k+1) begin
                lo=128*k;
                hi=lo+127;
                base=((lo+312)*RECIP)>>18;
                if(base>63) base=63;
                upper=base;
                boundary=128;
                if(base<63 && (((hi+312)*RECIP)>>18)>base) begin
                    upper=base+1;
                    boundary=(((base+1)*(1<<18)+RECIP-1)/RECIP)-312-lo;
                end
                thresholds[k]=boundary[7:0];
                for(b=0;b<8;b=b+1) begin
                    lower_step=phase_delta(base[5:0],b[2],b[1],b[0]);
                    upper_step=phase_delta(upper[5:0],b[2],b[1],b[0]);
                    steps[8*k+b]={upper_step,lower_step};
                end
            end
        end
        always @(posedge clk) begin
            step_pair<=steps[{bucket,previous_bit,current_bit,following_bit}];
            select_next<={1'b0,symbol_phase[6:0]}>=thresholds[bucket];
        end
        assign delta={{6{step[17]}},step};
    end else if(COMPACT_STEP) begin : compact
        reg [23:0] step;
        always @(posedge clk) step<=phase_delta(bin,previous_bit,current_bit,following_bit);
        assign delta=step;
    end else if (STAGE_STEP && TABLE_QUANTIZER && PHASE_WIDTH==15 &&
                 (SLOT_SAMPLES==19200 || SLOT_SAMPLES==31250)) begin : table_quantizer
        (* rom_style="block" *) reg [13:0] thresholds [0:255];
        reg [13:0] row;
        reg [6:0] offset;
        reg [5:0] index;
        reg [2:0] first_bits,second_bits;
        reg [23:0] step;
        integer k, base, lo, hi, threshold;
        initial begin
            for (k=0; k<256; k=k+1) begin
                lo=128*k;
                hi=lo+127;
                base=((lo+312)*RECIP)>>18;
                if (base>63) base=63;
                threshold=128;
                if (base<63 && ((hi+312)*RECIP)>>18 > base)
                    threshold=(((base+1)*(1<<18)+RECIP-1)/RECIP)-312-lo;
                thresholds[k]={base[5:0],threshold[7:0]};
            end
        end
        always @(posedge clk) begin
            row<=thresholds[symbol_phase[14:7]];
            offset<=symbol_phase[6:0];
            first_bits<={previous_bit,current_bit,following_bit};
            index<=row[13:8]+({1'b0,offset}>=row[7:0] ? 6'd1 : 6'd0);
            second_bits<=first_bits;
            step<=phase_delta(index,second_bits[2],second_bits[1],second_bits[0]);
        end
        assign delta=step;
    end else if(STAGE_STEP) begin : staged
        // The TX1 cadence monitor requires four radio clocks per DAC sample.
        reg [5:0] index;
        reg [2:0] bits;
        reg [23:0] step;
        always @(posedge clk) begin
            index<=bin;
            bits<={previous_bit,current_bit,following_bit};
            step<=phase_delta(index,bits[2],bits[1],bits[0]);
        end
        assign delta=step;
    end else begin : direct
        assign delta=phase_delta(bin,previous_bit,current_bit,following_bit);
    end endgenerate
    reg [23:0] carrier_phase;
    generate if(DEFER_PHASE_COMMIT) begin : deferred_phase
        reg advance;
        reg [23:0] phase_step;
        always @(posedge clk) begin
            advance<=valid && !reset_phase;
            phase_step<=delta;
            if(reset_phase) carrier_phase<=0;
            else if(advance) carrier_phase<=carrier_phase+phase_step;
        end
    end else begin : direct_phase
        always @(posedge clk) begin
            if(reset_phase) carrier_phase<=0;
            else if(valid) carrier_phase<=carrier_phase+delta;
        end
    end endgenerate
    wire [7:0] angle=carrier_phase[23:16]+carrier_phase[15];
    wire [15:0] cosine, sine;
    br_iq_sincos lut(.clk(clk),.angle(angle),.cosine(cosine),.sine(sine));
    assign i_out=valid ? cosine : 16'd0;
    assign q_out=valid ? sine : 16'd0;
endmodule
module br_iq_sincos #(parameter integer MIXER_ROM=0) (
    input wire clk,
    input wire [7:0] angle,
    output wire [15:0] cosine, sine
);
    function [9:0] quarter_sine;
        input [6:0] addr;
        begin case(addr)
            7'd0: quarter_sine=10'd0;
            7'd1: quarter_sine=10'd25;
            7'd2: quarter_sine=10'd50;
            7'd3: quarter_sine=10'd75;
            7'd4: quarter_sine=10'd100;
            7'd5: quarter_sine=10'd125;
            7'd6: quarter_sine=10'd150;
            7'd7: quarter_sine=10'd175;
            7'd8: quarter_sine=10'd200;
            7'd9: quarter_sine=10'd224;
            7'd10: quarter_sine=10'd249;
            7'd11: quarter_sine=10'd273;
            7'd12: quarter_sine=10'd297;
            7'd13: quarter_sine=10'd321;
            7'd14: quarter_sine=10'd345;
            7'd15: quarter_sine=10'd368;
            7'd16: quarter_sine=10'd391;
            7'd17: quarter_sine=10'd415;
            7'd18: quarter_sine=10'd437;
            7'd19: quarter_sine=10'd460;
            7'd20: quarter_sine=10'd482;
            7'd21: quarter_sine=10'd504;
            7'd22: quarter_sine=10'd526;
            7'd23: quarter_sine=10'd547;
            7'd24: quarter_sine=10'd568;
            7'd25: quarter_sine=10'd589;
            7'd26: quarter_sine=10'd609;
            7'd27: quarter_sine=10'd629;
            7'd28: quarter_sine=10'd649;
            7'd29: quarter_sine=10'd668;
            7'd30: quarter_sine=10'd687;
            7'd31: quarter_sine=10'd705;
            7'd32: quarter_sine=10'd723;
            7'd33: quarter_sine=10'd741;
            7'd34: quarter_sine=10'd758;
            7'd35: quarter_sine=10'd775;
            7'd36: quarter_sine=10'd791;
            7'd37: quarter_sine=10'd806;
            7'd38: quarter_sine=10'd822;
            7'd39: quarter_sine=10'd836;
            7'd40: quarter_sine=10'd851;
            7'd41: quarter_sine=10'd864;
            7'd42: quarter_sine=10'd877;
            7'd43: quarter_sine=10'd890;
            7'd44: quarter_sine=10'd902;
            7'd45: quarter_sine=10'd914;
            7'd46: quarter_sine=10'd925;
            7'd47: quarter_sine=10'd935;
            7'd48: quarter_sine=10'd945;
            7'd49: quarter_sine=10'd954;
            7'd50: quarter_sine=10'd963;
            7'd51: quarter_sine=10'd971;
            7'd52: quarter_sine=10'd979;
            7'd53: quarter_sine=10'd986;
            7'd54: quarter_sine=10'd992;
            7'd55: quarter_sine=10'd998;
            7'd56: quarter_sine=10'd1003;
            7'd57: quarter_sine=10'd1008;
            7'd58: quarter_sine=10'd1012;
            7'd59: quarter_sine=10'd1015;
            7'd60: quarter_sine=10'd1018;
            7'd61: quarter_sine=10'd1020;
            7'd62: quarter_sine=10'd1022;
            7'd63: quarter_sine=10'd1023;
            7'd64: quarter_sine=10'd1023;
            default: quarter_sine=0;
        endcase end
    endfunction
    function [15:0] sine_sample;
        input [7:0] angle;
        reg [6:0] addr;
        reg [15:0] magnitude;
        begin
            addr=angle[6] ? 7'd64-{1'b0,angle[5:0]} : {1'b0,angle[5:0]};
            if (MIXER_ROM && addr==7'd64) magnitude=16'h4000;
            else magnitude={2'b0,quarter_sine(addr),4'b0};
            sine_sample=angle[7] ? -magnitude : magnitude;
        end
    endfunction
    generate if (MIXER_ROM) begin : clocked
        (* rom_style="block" *) reg [31:0] coefficients [0:255];
        reg [31:0] pair;
        integer k;
        initial for (k=0; k<256; k=k+1)
            coefficients[k]={sine_sample(k+64),sine_sample(k)};
        always @(posedge clk) pair<=coefficients[angle];
        assign {cosine,sine}=pair;
    end else begin : direct
        assign cosine=sine_sample(angle+8'd64);
        assign sine=sine_sample(angle);
    end endgenerate
endmodule
`default_nettype wire
