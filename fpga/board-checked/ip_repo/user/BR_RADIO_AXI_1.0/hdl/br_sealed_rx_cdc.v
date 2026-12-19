`timescale 1ns/1ps
`default_nettype none
module br_sealed_rx_cdc #(parameter integer STOP_VERDICT=0,RESUME_RX=0) (
    input wire radio_clk,axi_ready,axi_clk,grant,linked,
    input wire [31:0] radio_epoch,epoch,
    input wire offer,seqn,resume_offer,
    output wire out_resume,
    input wire [31:0] ticket,
    input wire [175:0] data,
    output wire ready,verdict_valid,mic_ok,
    output wire [31:0] verdict_ticket,
    input wire retire,commit,aborted,
    input wire write,
    input wire [31:0] token,
    input wire [2:0] action,
    output wire [1:0] stop_auth,
    output wire command_ok,command_busy,present,sent,out_seqn,
    output wire [1:0] outcome,
    output wire [31:0] out_ticket,
    output wire [175:0] out_data
);
    localparam REQUEST=2'd0,ACCEPT=2'd1,REJECT=2'd2,ABORTED=2'd3,RELEASE=2'd3;
    localparam STOP_C=3'd4,STOP_P=3'd5,RESUME=3'd6;
    localparam HAS_RESUME=STOP_VERDICT==1 && RESUME_RX==1;
    localparam RECORD_BITS=HAS_RESUME ? 178 : 177;
    localparam ACTION_BITS=STOP_VERDICT==1 ? 3 : 2;
    localparam IDLE=0,WAIT_MIC=1,REPORT=2,WAIT_RELEASE=3;
    // ACL linked/epoch mask both views immediately, including while AXI is stopped.
    // Latch each cancellation until AXI resumes, then flush both toggles from one FF.
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] grant_ok,release_sync;
    always @(posedge axi_clk or negedge grant)
        if(!grant) grant_ok<=0; else grant_ok<={grant_ok[0],1'b1};
    always @(posedge axi_clk)
        release_sync<={release_sync[0],axi_ready && grant_ok[1]};
    wire resetn=release_sync[1];
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_run,axi_run;
    always @(posedge radio_clk or negedge resetn)
        if(!resetn) radio_run<=0; else radio_run<={radio_run[0],1'b1};
    always @(posedge axi_clk or negedge resetn)
        if(!resetn) axi_run<=0; else axi_run<={axi_run[0],1'b1};

    reg [1:0] state,result;
    reg [31:0] owner_id,owner_epoch;
    wire online=radio_run[1] && linked && |radio_epoch;
    wire current=online && owner_epoch==radio_epoch;
    wire forward_busy,arrived;
    wire [1:0] event_code;
    wire [31:0] event_epoch,event_id;
    wire [RECORD_BITS-1:0] event_record;
    wire [RECORD_BITS-1:0] source_record;
    generate if(HAS_RESUME) assign source_record={resume_offer,seqn,data};
    else assign source_record={seqn,data}; endgenerate
    assign ready=online && state==IDLE && !forward_busy;
    wire capture=ready && offer && |ticket;
    wire report=current && state==REPORT && !forward_busy;
    // A timeout can precede AXI capture. Serialize the terminal event behind its own offer.
    oc_hold_xfer #(.W(66+RECORD_BITS)) to_host(
        .sclk(radio_clk),.srstn(radio_run[1]),.start(capture || report),.busy(forward_busy),
        .sdata(report ? {result,owner_epoch,owner_id,{RECORD_BITS{1'b0}}} : {REQUEST,radio_epoch,ticket,source_record}),
        .dclk(axi_clk),.drstn(axi_run[1]),.dpulse(arrived),.ddata({event_code,event_epoch,event_id,event_record}));

    reg occupied,submitted;
    reg [1:0] code;
    reg [31:0] host_epoch,host_id;
    reg [RECORD_BITS-1:0] record;
    wire active=axi_run[1] && |epoch;
    wire publish=active && arrived && event_epoch==epoch && |event_id;
    assign present=active && occupied && host_epoch==epoch;
    assign sent=present && submitted;
    assign outcome=present ? code : REQUEST;
    assign out_ticket=present ? host_id : 32'd0;
    assign {out_seqn,out_data}=present && code==REQUEST ? record[176:0] : 177'd0;
    assign out_resume=HAS_RESUME && present && code==REQUEST && record[RECORD_BITS-1];
    wire reverse_busy,returned;
    wire [ACTION_BITS-1:0] return_code;
    wire [31:0] return_epoch,return_id;
    // Only ARM knows the decrypted opcode. Bind its STOP decision to a one-octet ACL-C candidate.
    wire stop_command=STOP_VERDICT==1 && (action==STOP_C || action==STOP_P) &&
                      record[7:3]==5'd1 && record[1:0]==2'd3;
    wire start_command=action==RESUME && record[7:3]==17 && record[1:0]==3 && record[15:9]==17;
    wire decision=out_resume ? start_command : (action==ACCEPT || action==REJECT || stop_command);
    wire legal=code==REQUEST ? !submitted && decision : action==RELEASE;
    assign command_busy=active && reverse_busy;
    assign command_ok=write && present && !reverse_busy && legal && token==host_id && !publish;
    oc_hold_xfer #(.W(64+ACTION_BITS)) to_radio(
        .sclk(axi_clk),.srstn(axi_run[1]),.start(command_ok),.busy(reverse_busy),
        .sdata({action[ACTION_BITS-1:0],host_epoch,host_id}),.dclk(radio_clk),.drstn(radio_run[1]),
        .dpulse(returned),.ddata({return_code,return_epoch,return_id}));
    always @(posedge axi_clk or negedge axi_run[1]) begin
        if(!axi_run[1]) begin
            occupied<=0;submitted<=0;code<=REQUEST;host_epoch<=0;host_id<=0;record<=0;
        end else if(publish && event_code==REQUEST && !present) begin
            occupied<=1;submitted<=0;code<=REQUEST;
            host_epoch<=event_epoch;host_id<=event_id;record<=event_record;
        end else if(!present) begin
            occupied<=0;submitted<=0;record<=0;
        end else if(publish && event_code!=REQUEST && event_id==host_id) begin
            submitted<=0;code<=event_code;record<=0;
        end else if(command_ok) begin
            if(action==RELEASE) occupied<=0;
            else submitted<=1;
        end
    end

    wire matched=current && returned && return_epoch==owner_epoch && return_id==owner_id;
    wire stop_decision=STOP_VERDICT==1 && (return_code==STOP_C || return_code==STOP_P);
    wire start_decision=HAS_RESUME && return_code==RESUME;
    assign verdict_valid=matched && state==WAIT_MIC && (return_code==ACCEPT || return_code==REJECT || stop_decision || start_decision);
    assign stop_auth=verdict_valid ? (stop_decision ? {1'b1,return_code[0]} : {1'b0,start_decision}) : 2'd0;
    assign verdict_ticket=verdict_valid ? owner_id : 32'd0;
    assign mic_ok=verdict_valid && (return_code==ACCEPT || stop_decision);
    always @(posedge radio_clk or negedge radio_run[1]) begin
        if(!radio_run[1]) begin
            state<=IDLE;result<=REQUEST;owner_epoch<=0;owner_id<=0;
        end else if(capture) begin
            owner_id<=ticket;owner_epoch<=radio_epoch;state<=WAIT_MIC;
        end else if(!current) state<=IDLE;
        else case(state)
            WAIT_MIC: if(aborted || retire) begin
                if(aborted || !verdict_valid || ticket!=owner_id || commit!=(mic_ok || start_decision)) result<=ABORTED;
                else result<=commit ? ACCEPT : REJECT;
                state<=REPORT;
            end
            REPORT: if(report) state<=WAIT_RELEASE;
            WAIT_RELEASE: if(matched && return_code==RELEASE) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
`default_nettype wire
