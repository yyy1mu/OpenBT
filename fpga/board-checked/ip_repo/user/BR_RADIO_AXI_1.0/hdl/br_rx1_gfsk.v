`timescale 1ns/1ps
`default_nettype none
module br_rx_level #(parameter integer MIN_LEVEL=64) (
    input wire [15:0] adc_i,adc_q,
    output wire below_level
);
    wire signed [11:0] i_sample=adc_i[11:0],q_sample=adc_q[11:0];
    wire [11:0] i_abs=i_sample[11] ? -i_sample : i_sample;
    wire [11:0] q_abs=q_sample[11] ? -q_sample : q_sample;
    wire [12:0] magnitude={1'b0,i_abs}+{1'b0,q_abs};
    assign below_level=magnitude<MIN_LEVEL;
endmodule

// 4 Msamples/s of frequency decisions, tagged with the later ADC tick of
// each differential pair. Packet timing is selected by the access detector.
module br_rx1_gfsk #(parameter integer SLOT_SAMPLES=31250, MIN_LEVEL=64, EXTERNAL_LEVEL=0, EXTERNAL_TICK_CHECK=0) (
    input wire clk,rst_n,enable,sample_valid,tick_source_ok,adc_valid_i,adc_valid_q,
    input wire [15:0] adc_i,adc_q,
    input wire [63:0] sample_tick,
    output wire quarter_valid,bit_value,loss,stream_fault,
    output wire signed [24:0] metric,
    output reg [63:0] quarter_tick,
    output reg quarter_pending,
    input wire sample_below_level,sample_tick_adjacent
);
    wire signed [11:0] i_sample=adc_i[11:0];
    wire signed [11:0] q_sample=adc_q[11:0];
    wire weak_sample;
    generate if(EXTERNAL_LEVEL) begin : sampled_level
        assign weak_sample=sample_below_level;
    end else begin : direct_level
        br_rx_level #(.MIN_LEVEL(MIN_LEVEL)) threshold(.adc_i(adc_i),.adc_q(adc_q),.below_level(weak_sample));
    end endgenerate
    reg tracking;
    reg [63:0] expected_tick;
    wire paired=adc_valid_i && adc_valid_q;
    wire tick_adjacent=EXTERNAL_TICK_CHECK ? sample_tick_adjacent : sample_tick==expected_tick;
    assign stream_fault=!rst_n || !enable || !tick_source_ok || adc_valid_i!=adc_valid_q || paired!=sample_valid ||
        (sample_valid && tracking && !tick_adjacent);
    assign loss=stream_fault || (sample_valid && weak_sample);

    localparam integer PW=$clog2(SLOT_SAMPLES+2500);
    reg [PW-1:0] phase;
    wire [PW-1:0] advanced=phase+2500;
    wire boundary=advanced>=SLOT_SAMPLES;
    reg signed [11:0] previous_i,previous_q;
    reg signed [23:0] iq,qi;
    reg product_valid;
    reg [63:0] product_tick;
    reg signed [24:0] difference;
    assign quarter_valid=quarter_pending && !loss;
    assign metric=difference;
    assign bit_value=!difference[24];
    always @(posedge clk) begin
        product_valid<=0;
        quarter_pending<=0;
        if(loss) begin
            tracking<=0;
            phase<=0;
        end else begin
            if(product_valid) begin
                difference<=$signed({iq[23],iq})-$signed({qi[23],qi});
                quarter_tick<=product_tick;
                quarter_pending<=1;
            end
            if(sample_valid) begin
                expected_tick<=sample_tick+1'b1;
                tracking<=1;
                if(tracking) phase<=boundary ? advanced-SLOT_SAMPLES : advanced;
                if(!tracking || boundary) begin
                    previous_i<=i_sample;
                    previous_q<=q_sample;
                    if(tracking) begin
                        iq<=previous_i*q_sample;
                        qi<=previous_q*i_sample;
                        product_tick<=sample_tick;
                        product_valid<=1;
                    end
                end
            end
        end
    end
endmodule

module br_rx_tick_cadence (
    input wire clk,valid,
    input wire [63:0] tick,
    output wire adjacent
);
    reg [63:0] expected;
    reg [3:0] match;
    genvar word;
    generate for(word=0;word<4;word=word+1) begin : words
        wire carry;
        if(word==0) assign carry=1'b1;
        else assign carry=&tick[word*16-1:0];
        always @(posedge clk) if(valid) begin
            expected[word*16+:16]<=tick[word*16+:16]+carry;
            match[word]<=tick[word*16+:16]==expected[word*16+:16];
        end
    end endgenerate
    assign adjacent=&match;
endmodule
`default_nettype wire
