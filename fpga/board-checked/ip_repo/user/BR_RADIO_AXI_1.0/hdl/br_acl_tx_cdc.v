`timescale 1ns/1ps
`default_nettype none
module br_acl_tx_cdc #(parameter integer SEALED_DM1_TX=0,RESUME_TX=0) (
    input wire axi_clk,axi_rstn,radio_clk,radio_released,axi_released,linked,
    input wire [31:0] epoch,
    input wire write,full,
    input wire [5:0] index,
    input wire [31:0] value,
    output wire [2:0] status,
    output wire [31:0] ticket,completed,
    output wire tx_valid,tx_dh1,tx_resume,
    output wire [223:0] tx_data,
    input wire sealed_write,tx_rejected,tx_abort,
    output wire [4:0] tx_meta,sealed_status,
    output wire [31:0] sealed_ticket,sealed_completed,sealed_rejected,sealed_aborted,
    input wire tx_ready,tx_acked
);

    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] request_sync,done_sync;


    reg [229:0] staging,held,published;
    reg sealing,seal_issued,seal_invalid,refused,aborted;
    reg [31:0] seal_serial,seal_receipt,seal_refusal,seal_abort;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] refused_sync,aborted_sync;
    reg [7:0] written;
    reg [31:0] serial,receipt;
    reg request,done,invalid,issued,pending,inflight;
    always @(posedge axi_clk or negedge axi_released)
        if(!axi_released) begin done_sync<=0; refused_sync<=0; aborted_sync<=0; end
        else begin
            done_sync<={done_sync[0],done};
            refused_sync<={refused_sync[0],refused};
            aborted_sync<={aborted_sync[0],aborted};
        end
    always @(posedge radio_clk or negedge radio_released)
        if(!radio_released) request_sync<=0; else request_sync<={request_sync[0],request};
    wire active=axi_released && |epoch;
    // One request; exactly one return level remains asserted through request release.
    wire returned=done_sync[1] || refused_sync[1] || aborted_sync[1];
    wire busy=request || returned;
    wire failed=|seal_refusal || |seal_abort;
    wire seal=SEALED_DM1_TX==1 && sealed_write;
    wire writing=active && write && index>=51 && index<=59 && (seal ? !failed : !sealing);
    wire well_formed=full && (index!=58 || (seal ? value[31:6]==0 && (RESUME_TX==1 || !value[5]) && value[4] && |value[2:0] : value[31:1]==0));
    wire commit=writing && index==59 && !busy && seal==sealing && well_formed && value==epoch && (&written) &&
                (staging[224] && !seal ? ((staging[1:0]==1 || staging[1:0]==2) && staging[7:3]<=27) :
                                (staging[1:0]!=0 && staging[7:3]<=17));
    // ARM checks shared queue idle before reading either receipt. Sealing is an epoch lock, not occupancy.
    assign status=active ? {invalid,busy,!busy} : 3'd0;
    assign sealed_status=active ? {failed,sealing,seal_invalid,busy,!busy && !failed} : 5'd0;
    assign sealed_ticket=active && seal_issued ? seal_serial : 0;
    assign sealed_completed=active ? seal_receipt : 0;
    assign sealed_rejected=active ? seal_refusal : 0;
    assign sealed_aborted=active ? seal_abort : 0;
    assign ticket=active && issued ? serial : 0;
    assign completed=active ? receipt : 0;
    always @(posedge axi_clk) begin
        if(!axi_rstn) serial<=0;
        else if(commit && !seal) serial<=serial==32'hffffffff ? 32'd1 : serial+1'b1;
        if(!axi_rstn) seal_serial<=0;
        else if(commit && seal) seal_serial<=seal_serial==32'hffffffff ? 32'd1 : seal_serial+1'b1;
        if(commit) held<=staging;
        if(writing && !busy && well_formed) case(index)
            51: staging[31:0]<=value;
            52: staging[63:32]<=value;
            53: staging[95:64]<=value;
            54: staging[127:96]<=value;
            55: staging[159:128]<=value;
            56: staging[191:160]<=value;
            57: staging[223:192]<=value;
            58: staging[229:224]<=seal ? {value[4:0],value[5]} : {5'd0,value[0]};
            default: begin end
        endcase
    end
    always @(posedge axi_clk or negedge axi_released) begin
        if(!axi_released) begin
            request<=0; written<=0; invalid<=0; issued<=0; receipt<=0;
            sealing<=0; seal_issued<=0; seal_invalid<=0; seal_receipt<=0; seal_refusal<=0; seal_abort<=0;
        end else if(!active) begin
            request<=0; written<=0; invalid<=0; issued<=0; receipt<=0;
            sealing<=0; seal_issued<=0; seal_invalid<=0; seal_receipt<=0; seal_refusal<=0; seal_abort<=0;
        end else begin
            if(request && returned) begin
                request<=0;
                if(!sealing) receipt<=serial;
                else if(aborted_sync[1]) seal_abort<=seal_serial;
                else if(refused_sync[1]) seal_refusal<=seal_serial;
                else seal_receipt<=seal_serial;
            end
            if(sealing && write && !seal) invalid<=1;
            if(writing) begin
                if(seal && !busy) sealing<=1;
                if(commit) begin
                    request<=1; written<=0;
                    if(seal) begin seal_issued<=1; seal_invalid<=0; end
                    else begin issued<=1; invalid<=0; end
                end else if(busy || !well_formed || index==59) begin
                    written<=0;
                    if(seal) seal_invalid<=1; else invalid<=1;
                end else if(seal && !sealing) written<=8'd1<<(index-51);
                else written[index-51]<=1;
            end
        end
    end

    wire capture=linked && request_sync[1] && !pending && !inflight && !done && !refused && !aborted;
    wire encrypted=SEALED_DM1_TX==1 && published[229];
    assign tx_valid=radio_released && linked && pending && request_sync[1];
    assign tx_meta=tx_valid && encrypted ? published[229:225] : 5'd0;
    // The DM1-only encrypted mailbox reuses the DH1 bit as an explicit resume marker.
    assign tx_resume=RESUME_TX==1 && tx_valid && encrypted && published[224];
    assign tx_dh1=tx_valid && !encrypted && published[224];
    assign tx_data=tx_valid ? published[223:0] : 224'd0;
    always @(posedge radio_clk) if(capture) published<=held;
    always @(posedge radio_clk or negedge radio_released) begin
        if(!radio_released) begin
            pending<=0; inflight<=0; done<=0; refused<=0; aborted<=0;
        end else if(!linked || !request_sync[1]) begin
            pending<=0; inflight<=0; done<=0; refused<=0; aborted<=0;
        end else if(capture) pending<=1;
        else if(tx_valid && tx_ready) begin
            pending<=0;
            if(encrypted && tx_rejected) refused<=1;
            else inflight<=1;
        end else if(encrypted && (pending || (inflight && tx_abort))) begin
            pending<=0; inflight<=0; aborted<=1;
        end else if(inflight && tx_acked) begin done<=1; inflight<=0; end
    end
endmodule
`default_nettype wire
