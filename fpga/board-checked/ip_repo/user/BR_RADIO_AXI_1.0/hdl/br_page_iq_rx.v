`timescale 1ns/1ps
`default_nettype none
module br_page_iq_rx #(parameter integer SLOT_SAMPLES=31250, EXTERNAL_LEVEL=0, EXTERNAL_TICK_CHECK=0, PIPELINE_FHS_ABORT=0, SEALED_DM1_RX=0, RESUME_RX=0) (
    input wire clk,rst_n,page_window,sample_valid,tick_source_ok,adc_valid_i,adc_valid_q,
    input wire [15:0] adc_i,adc_q,
    input wire [63:0] sample_tick,local_dac,
    input wire [4:0] page_phase,
    input wire [7:0] local_uap,
    input wire poll_window,scan_window,
    output reg page_id_seen,
    output wire scan_quarter,
    output reg [63:0] page_id_tick,
    input wire [63:0] connection_sync,
    input wire [27:0] slot_clock,
    input wire [2:0] connection_lt,
    input wire [7:0] central_uap,
    output wire null_verified,header_arqn,header_flow,
    output wire poll_verified,dm1_header,afh_verified,afh_mode,afh_seqn,
    output wire [31:0] afh_instant,
    output wire [79:0] afh_map,
    output reg body_start,
    output wire [63:0] packet_tick,
    output wire verified,
    output wire [47:0] central_address,
    output wire [25:0] clk27_2,
    output wire [2:0] lt_addr,
    output wire [63:0] sync_word,
    output wire dm1_verified,dm1_seqn,
    output wire [143:0] dm1_data,
    output reg [63:0] candidate_tick,
    input wire sample_below_level,sample_tick_adjacent,
    output wire header_seqn,
    output wire dh1_header,dh1_verified,dh1_seqn,
    output wire [223:0] dh1_data,
    output wire [23:0] central_cod,
    output wire [2:0] header_diag,
    input wire sealed_mode,resume_mode,resume_ack,
    output wire resume_crc_ok,
    output wire sealed_header,sealed_crc_ok,sealed_seqn,sealed_arqn,sealed_flow,
    output wire sealed_dh1,sealed_dh1_header,
    output wire [255:0] sealed_data,
    output wire [225:0] plain_dh1_candidate
);
    wire qvalid,quarter_pending,bit_value,loss,stream_fault;
    wire signed [24:0] metric;
    wire [63:0] qtick;
    wire [2:0] rx_mode={scan_window,poll_window,page_window};
    reg [2:0] last_mode;
    reg last_sealed;
    always @(posedge clk) last_sealed<=rst_n && sealed_mode;
    always @(posedge clk) begin
        if(!rst_n) last_mode<=0;
        else last_mode<=rx_mode;
    end
    wire receive_enabled=(rx_mode==3'b001 || rx_mode==3'b010 || rx_mode==3'b100) && rx_mode==last_mode &&
        (!poll_window || sealed_mode==last_sealed);
    br_rx1_gfsk #(.SLOT_SAMPLES(SLOT_SAMPLES),.EXTERNAL_LEVEL(EXTERNAL_LEVEL),.EXTERNAL_TICK_CHECK(EXTERNAL_TICK_CHECK)) discriminator (
        .sample_below_level(sample_below_level),.sample_tick_adjacent(sample_tick_adjacent),
        .clk(clk),.rst_n(rst_n),.enable(receive_enabled),.sample_valid(sample_valid),.tick_source_ok(tick_source_ok),
        .adc_valid_i(adc_valid_i),.adc_valid_q(adc_valid_q),.adc_i(adc_i),.adc_q(adc_q),.sample_tick(sample_tick),
        .quarter_valid(qvalid),.quarter_pending(quarter_pending),.bit_value(bit_value),.loss(loss),.stream_fault(stream_fault),.metric(metric),.quarter_tick(qtick));
    wire [63:0] access_sync=last_mode[1] ? connection_sync : local_dac;
    wire first_bit=access_sync[0], last_bit=access_sync[63];
    wire [71:0] expected={{2{last_bit,~last_bit}},access_sync,{2{~first_bit,first_bit}}};
    reg [283:0] history;
    reg [8:0] filled;
    wire [71:0] candidate;
    assign candidate[71]=bit_value;
    genvar k;
    generate for(k=0;k<71;k=k+1) begin: taps
        assign candidate[k]=history[4*(71-k)-1];
    end endgenerate
    wire matched_id=filled>=268 && candidate[71:4]==expected[67:0];
    wire matched=filled==284 && candidate==expected;
    // Rank the four possible sampling phases by the summed absolute
    // discriminator response on the four alternating trailer symbols.
    wire [24:0] magnitude=metric[24] ? -metric : metric;
    wire [14:0] weight=magnitude[24:10];
    reg [179:0] weights;
    wire [16:0] score={2'b0,weight}+weights[59:45]+weights[119:105]+weights[179:165];
    reg [16:0] best_score;
    reg [1:0] phase,best_phase,remaining;
    reg [63:0] best_anchor;
    // The final access bit is symbol 71. The differential pair midpoint
    // trails its ending timestamp by 1/8 symbol; aim for the bit center.
    localparam integer ANCHOR_OFFSET=(573*SLOT_SAMPLES+2500)/5000;
    localparam integer ID_ANCHOR_OFFSET=(541*SLOT_SAMPLES+2500)/5000;
    wire [63:0] quarter_anchor=qtick-ANCHOR_OFFSET;
    reg [8:0] symbols_left;
    reg [6:0] flush_clocks;
    localparam SEARCH=0, CHOOSE=1, BODY=2, FLUSH=3;
    reg [1:0] state;
    reg symbol_valid,symbol;
    wire better=matched && score>best_score;
    wire abort_rx=stream_fault || (loss && state!=FLUSH);
    assign scan_quarter=scan_window && qvalid && !abort_rx && state==SEARCH;
    reg [63:0] accepted_tick;
    assign packet_tick=body_start ? candidate_tick : accepted_tick;
    always @(posedge clk) begin
        // A fault clears filled before either correlator can use a partial history.
        if(quarter_pending && state!=FLUSH) begin
            history<={history[282:0],bit_value};
            weights<={weights[164:0],weight};
        end
        if(state==CHOOSE && remaining==1) candidate_tick<=better ? quarter_anchor : best_anchor;
        if(body_start) accepted_tick<=candidate_tick;
    end
    wire decoded;
    wire null_decoded,decoded_arqn,decoded_flow;
    wire poll_decoded,dm1_start,dm1_decoded,afh_decoded;
    wire dh1_start,dh1_decoded,dh1_seqn_raw;
    wire [255:0] dh1_data_raw;
    wire [6:0] payload_whitening;
    wire clear_rx=!abort_rx && poll_window && !sealed_mode;
    wire sealed_rx=SEALED_DM1_RX && !abort_rx && poll_window && sealed_mode;
    wire sealed_decoded,sealed_seqn_raw,resume_decoded;
    wire [175:0] sealed_data_raw;
    wire sealed_dm_start=dm1_start && sealed_rx;
    wire sealed_dh_enabled=sealed_rx && !resume_mode;
    wire sealed_dh_start=dh1_start && sealed_rx;
    assign sealed_dh1_header=sealed_dh_start;
    assign sealed_header=sealed_dm_start || sealed_dh_start;
    wire header_paused=resume_mode && !(RESUME_RX && resume_ack && sealed_header);
    assign sealed_arqn=sealed_header && decoded_arqn;
    assign sealed_flow=sealed_header && decoded_flow;
    assign sealed_dh1=dh1_decoded && sealed_dh_enabled;
    assign sealed_crc_ok=(sealed_decoded && sealed_rx) || sealed_dh1;
    assign resume_crc_ok=RESUME_RX && resume_mode && sealed_rx && resume_decoded;
    assign sealed_seqn=sealed_dh1 ? dh1_seqn_raw : (sealed_crc_ok || resume_crc_ok) && sealed_seqn_raw;
    assign sealed_data=sealed_dh1 ? dh1_data_raw : (sealed_crc_ok || resume_crc_ok) ? {80'd0,sealed_data_raw} : 256'd0;
    assign dm1_header=dm1_start && clear_rx;
    assign dm1_verified=dm1_decoded && clear_rx;
    assign afh_verified=afh_decoded && clear_rx;
    assign dh1_header=dh1_start && clear_rx;
    assign plain_dh1_candidate=dh1_decoded && !sealed_mode && !last_sealed ? {1'b1,dh1_seqn_raw,dh1_data_raw[223:0]} : 226'd0;
    assign dh1_verified=dh1_decoded && clear_rx;
    assign dh1_data=dh1_verified ? dh1_data_raw[223:0] : 224'd0;
    assign dh1_seqn=dh1_verified && dh1_seqn_raw;
    br_dh1_rx dh1_decoder(.clk(clk),.rst_n(rst_n),.sealed_mode(sealed_mode),.abort_rx(!(clear_rx || (sealed_rx && !header_paused))),
        .body_start(body_start && poll_window),.dh1_start(dh1_header || sealed_dh_start),.symbol_valid(symbol_valid),.symbol(symbol),
        .payload_whitening(payload_whitening),.central_uap(central_uap),.header_seqn(header_seqn),
        .packet_verified(dh1_decoded),.packet_data(dh1_data_raw),.packet_seqn(dh1_seqn_raw));
    br_dm1_afh_rx #(.SEALED_DM1_RX(SEALED_DM1_RX),.RESUME_RX(RESUME_RX)) afh_decoder(.clk(clk),.rst_n(rst_n),.abort_rx(abort_rx || !poll_window || body_start),
        .resume_mode(header_paused),.resume_crc_ok(resume_decoded),.sealed_mode(sealed_mode),.sealed_crc_ok(sealed_decoded),.sealed_data(sealed_data_raw),.sealed_seqn(sealed_seqn_raw),
        .dm1_start(dm1_header || sealed_dm_start),.symbol_valid(symbol_valid),.symbol(symbol),.payload_whitening(payload_whitening),
        .central_uap(central_uap),.header_seqn(header_seqn),.verified(afh_decoded),.mode(afh_mode),
        .seqn(afh_seqn),.instant(afh_instant),.channel_map(afh_map),.packet_verified(dm1_decoded),
        .packet_data(dm1_data),.packet_seqn(dm1_seqn));
    assign verified=decoded && !abort_rx && page_window;
    assign null_verified=null_decoded && !abort_rx && poll_window;
    wire forward_flags=clear_rx || null_verified || poll_verified;
    assign header_arqn=decoded_arqn && forward_flags;
    assign header_flow=decoded_flow && forward_flags;
    assign poll_verified=poll_decoded && !abort_rx && poll_window;
    br_poll_header_rx poll_decoder(.clk(clk),.rst_n(rst_n),.abort_rx(abort_rx || !poll_window),
        .body_start(body_start && poll_window),.symbol_valid(symbol_valid),.symbol(symbol),.slot_clock(slot_clock),
        .lt_addr(connection_lt),.central_uap(central_uap),.verified(poll_decoded),.header_diag(header_diag),
        .null_verified(null_decoded),.arqn(decoded_arqn),.flow(decoded_flow),.dm1_start(dm1_start),.dh1_start(dh1_start),.seqn(header_seqn),.payload_whitening(payload_whitening));
    br_page_fhs_rx #(.PIPELINE_ABORT(PIPELINE_FHS_ABORT)) decoder(.clk(clk),.rst_n(rst_n),.abort_rx(abort_rx || !page_window),.body_start(body_start && page_window),
        .symbol_valid(symbol_valid),.symbol(symbol),.phase(page_phase),.local_uap(local_uap),
        .verified(decoded),.central_address(central_address),.central_cod(central_cod),.clk27_2(clk27_2),.lt_addr(lt_addr),.sync_word(sync_word));
    always @(posedge clk) begin
        page_id_seen<=0;
        body_start<=0;
        symbol_valid<=0;
        if(abort_rx || dm1_verified || dh1_verified || sealed_crc_ok || resume_crc_ok) begin
            state<=SEARCH;
            filled<=0;
            phase<=0;
        end else if(state==FLUSH) begin
            flush_clocks<=flush_clocks-1'b1;
            if(dm1_header || dh1_header || sealed_header) begin
                state<=BODY; symbols_left<=sealed_dm_start ? 9'd300 : sealed_dh_start ? 9'd272 : 9'd240;
            end
            else if(verified || poll_verified || null_verified || flush_clocks==0) begin state<=SEARCH; filled<=0; end
        end else if(qvalid) begin
            phase<=phase+1'b1;
            if(filled<284) filled<=filled+1'b1;
            case(state)
                SEARCH: if(scan_window && matched_id) begin
                    page_id_seen<=1;
                    page_id_tick<=qtick-ID_ANCHOR_OFFSET;
                    filled<=0;
                end else if(!scan_window && matched) begin
                    state<=CHOOSE; remaining<=3;
                    best_phase<=phase;best_score<=score;best_anchor<=quarter_anchor;
                end
                CHOOSE: begin
                    if(better) begin best_score<=score;best_phase<=phase;best_anchor<=quarter_anchor;end
                    remaining<=remaining-1'b1;
                    if(remaining==1) begin
                        body_start<=1; symbols_left<=poll_window ? 9'd54 : 9'd294; state<=BODY;
                    end
                end
                BODY: if(phase==best_phase) begin
                    symbol_valid<=1;symbol<=bit_value;symbols_left<=symbols_left-1'b1;
                    if(symbols_left==1) begin state<=FLUSH;flush_clocks<=96;end
                end
                default: state<=SEARCH;
            endcase
        end
    end
endmodule
`default_nettype wire
