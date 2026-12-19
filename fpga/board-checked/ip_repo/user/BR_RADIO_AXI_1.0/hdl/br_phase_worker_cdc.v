`timescale 1ns/1ps
`default_nettype none
module br_phase_worker_cdc #(
    parameter integer HALF_SLOT_SAMPLES=9600, SPLIT_WORK_DATA=0,
    parameter integer WIDTH=$clog2(HALF_SLOT_SAMPLES+(40*HALF_SLOT_SAMPLES+624)/625+1)
) (
    input wire rf_clk,ctrl_clk,rf_rstn,ctrl_rstn,live,cancel,capture,mode,
    input wire [63:0] packet,edge_stamp,
    output wire ready,phase_ok,
    output wire signed [WIDTH:0] offset,
    output wire [WIDTH-1:0] corrected_end
);
    localparam integer SLOT=2*HALF_SLOT_SAMPLES;
    localparam integer NORMAL_WINDOW=(10*SLOT+624)/625, RECOVERY_WINDOW=(20*SLOT+624)/625, MAX_SLEW=(SLOT+624)/625;
    localparam integer PHASE_BITS=$clog2(RECOVERY_WINDOW+1), RESULT_BITS=2*WIDTH+2;
    localparam [WIDTH-1:0] NORMAL_END=HALF_SLOT_SAMPLES-1;
    wire [128:0] key={mode,packet,edge_stamp};
    reg [128:0] queued_key,await_key,cached_key;
    reg queued,inflight,poisoned,filled;
    reg [RESULT_BITS-1:0] cached_result;
    wire request_busy,request_pulse,response_busy,response_pulse;
    wire [128:0] ctrl_key;
    wire [RESULT_BITS-1:0] response_word;
    wire usable=rf_rstn && live && !cancel;
    wire dispatch=usable && !capture && queued && !inflight && !request_busy;
    assign ready=usable && !capture && filled && cached_key==key;
    assign phase_ok=ready && cached_result[RESULT_BITS-1];
    assign {offset,corrected_end}=cached_result[RESULT_BITS-2:0];
    wire request_start;
    wire [128:0] request_key;
    generate if (SPLIT_WORK_DATA) begin : split_data
        reg launch;
        always @(posedge rf_clk or negedge rf_rstn) begin
            if(!rf_rstn) launch<=0;
            else launch<=dispatch;
        end
        assign request_start=launch;
        assign request_key=await_key;
        always @(posedge rf_clk) begin
            if(capture) queued_key<=key;
            if(!inflight) await_key<=queued_key;
            if(response_pulse && inflight) begin
                cached_key<=await_key;
                cached_result<=response_word;
            end
        end
    end else begin : direct_data
        assign request_start=dispatch;
        assign request_key=queued_key;
        always @(posedge rf_clk) begin
            if(rf_rstn && usable && capture) queued_key<=key;
            if(rf_rstn && dispatch) await_key<=queued_key;
            if(rf_rstn && inflight && response_pulse && !poisoned && usable && !capture && await_key==key) begin
                cached_key<=await_key;
                cached_result<=response_word;
            end
        end
    end endgenerate
    oc_hold_xfer #(.W(129)) request_xfer(.sclk(rf_clk),.srstn(rf_rstn),.start(request_start),.sdata(request_key),.busy(request_busy),
        .dclk(ctrl_clk),.drstn(ctrl_rstn),.dpulse(request_pulse),.ddata(ctrl_key));

    localparam [1:0] IDLE=0,COMPUTE=1,RETURN=2;
    reg [1:0] work_state;
    reg phase_q,mode_q;
    reg signed [WIDTH:0] offset_q;
    reg [RESULT_BITS-1:0] result_q;
    wire ctrl_mode=ctrl_key[128];
    wire [PHASE_BITS:0] delta;
    wire forward_near,backward_near;
    br_clock_tick_delta #(.BITS(PHASE_BITS)) phase_distance(.later(ctrl_key[127:64]),.earlier(ctrl_key[63:0]),
        .delta(delta),.forward_near(forward_near),.backward_near(backward_near));
    wire [PHASE_BITS-1:0] late_limit=ctrl_mode ? RECOVERY_WINDOW : NORMAL_WINDOW;
    wire [PHASE_BITS-1:0] early_limit=ctrl_mode ? -RECOVERY_WINDOW : -NORMAL_WINDOW;
    wire phase_valid=(forward_near && delta[PHASE_BITS-1:0]<=late_limit) ||
                     (backward_near && delta[PHASE_BITS-1:0]>=early_limit);
    wire [WIDTH:0] magnitude=offset_q[WIDTH] ? -offset_q : offset_q;
    wire [WIDTH-1:0] correction=(magnitude>>1)>MAX_SLEW ? MAX_SLEW : magnitude>>1;
    wire [WIDTH-1:0] new_end=mode_q ? NORMAL_END+offset_q[WIDTH-1:0] :
                                     offset_q[WIDTH] ? NORMAL_END-correction : NORMAL_END+correction;
    wire send_response=work_state==RETURN && !response_busy;
    oc_hold_xfer #(.W(RESULT_BITS)) response_xfer(.sclk(ctrl_clk),.srstn(ctrl_rstn),.start(send_response),.sdata(result_q),.busy(response_busy),
        .dclk(rf_clk),.drstn(rf_rstn),.dpulse(response_pulse),.ddata(response_word));
    always @(posedge ctrl_clk or negedge ctrl_rstn) begin
        if(!ctrl_rstn) work_state<=IDLE;
        else case(work_state)
            IDLE: if(request_pulse) begin
                {phase_q,mode_q}<={phase_valid,ctrl_mode};offset_q<=$signed(delta);work_state<=COMPUTE;
            end
            COMPUTE: begin result_q<={phase_q,offset_q,new_end};work_state<=RETURN;end
            RETURN: if(send_response) work_state<=IDLE;
            default: work_state<=IDLE;
        endcase
    end
    always @(posedge rf_clk or negedge rf_rstn) begin
        if(!rf_rstn) begin queued<=0;inflight<=0;poisoned<=0;filled<=0;end
        else begin
            if(!usable) begin queued<=0;filled<=0;end
            else if(capture) begin queued<=1;filled<=0;end
            else begin
                if(dispatch) queued<=0;
                if(filled && cached_key!=key) filled<=0;
            end
            if(dispatch) begin inflight<=1;poisoned<=0;end
            else if(inflight) begin
                if(!usable || capture || await_key!=key) poisoned<=1;
                if(response_pulse) begin
                    inflight<=0;
                    if(!poisoned && usable && !capture && await_key==key) begin
                        filled<=1;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
