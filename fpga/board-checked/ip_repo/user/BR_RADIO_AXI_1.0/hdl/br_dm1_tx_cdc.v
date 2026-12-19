`timescale 1ns/1ps
`default_nettype none
module br_dm1_tx_cdc (
    input wire axi_clk,axi_rstn,radio_clk,radio_rstn,grant,linked,
    input wire [31:0] epoch,
    input wire write,full,
    input wire [5:0] index,
    input wire [31:0] value,
    output wire [2:0] status,
    output wire [31:0] ticket,completed,
    output wire tx_valid,
    output wire [143:0] tx_data,
    input wire tx_ready,tx_acked
);
    wire resetn=axi_rstn && radio_rstn && grant;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] axi_run,radio_run;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] request_sync,done_sync;
    always @(posedge axi_clk or negedge resetn)
        if(!resetn) axi_run<=0; else axi_run<={axi_run[0],1'b1};
    always @(posedge radio_clk or negedge resetn)
        if(!resetn) radio_run<=0; else radio_run<={radio_run[0],1'b1};

    reg [143:0] staging,held,published;
    reg [4:0] written;
    reg [31:0] serial,receipt;
    reg request,done,invalid,issued,pending,inflight;
    always @(posedge axi_clk or negedge axi_run[1])
        if(!axi_run[1]) done_sync<=0; else done_sync<={done_sync[0],done};
    always @(posedge radio_clk or negedge radio_run[1])
        if(!radio_run[1]) request_sync<=0; else request_sync<={request_sync[0],request};
    wire active=axi_run[1] && |epoch;
    wire busy=request || done_sync[1];
    wire writing=active && write && index>=45 && index<=50;
    wire well_formed=full && (index!=49 || value[31:16]==0);
    wire commit=writing && index==50 && !busy && well_formed && value==epoch && (&written) &&
                staging[1:0]!=0 && staging[7:3]<=17;
    assign status=active ? {invalid,busy,!busy} : 3'd0;
    assign ticket=active && issued ? serial : 0;
    assign completed=active ? receipt : 0;
    always @(posedge axi_clk) begin
        if(!axi_rstn) serial<=0;
        else if(commit) serial<=serial==32'hffffffff ? 32'd1 : serial+1'b1;
        if(commit) held<=staging;
        if(writing && !busy && well_formed) case(index)
            45: staging[31:0]<=value;
            46: staging[63:32]<=value;
            47: staging[95:64]<=value;
            48: staging[127:96]<=value;
            49: staging[143:128]<=value[15:0];
            default: begin end
        endcase
    end
    always @(posedge axi_clk or negedge axi_run[1]) begin
        if(!axi_run[1]) begin
            request<=0; written<=0; invalid<=0; issued<=0; receipt<=0;
        end else if(!active) begin
            request<=0; written<=0; invalid<=0; issued<=0; receipt<=0;
        end else begin
            if(request && done_sync[1]) begin request<=0; receipt<=serial; end
            if(writing) begin
                if(commit) begin request<=1; issued<=1; invalid<=0; written<=0; end
                else if(busy || !well_formed || index==50) begin written<=0; invalid<=1; end
                else written[index-45]<=1;
            end
        end
    end

    wire capture=linked && request_sync[1] && !pending && !inflight && !done;
    assign tx_valid=radio_run[1] && linked && pending && request_sync[1];
    assign tx_data=tx_valid ? published : 144'd0;
    always @(posedge radio_clk) if(capture) published<=held;
    always @(posedge radio_clk or negedge radio_run[1]) begin
        if(!radio_run[1]) begin
            pending<=0; inflight<=0; done<=0;
        end else if(!linked) begin
            pending<=0; inflight<=0; done<=0;
        end else begin
            if(!request_sync[1]) begin pending<=0; inflight<=0; done<=0; end
            else if(capture) pending<=1;
            else if(tx_valid && tx_ready) begin pending<=0; inflight<=1; end
            else if(inflight && tx_acked) begin done<=1; inflight<=0; end
        end
    end
endmodule
`default_nettype wire
