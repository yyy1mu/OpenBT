`timescale 1ns/1ps
`default_nettype none
module br_dm1_cdc (
    input wire radio_clk,radio_rstn,axi_clk,axi_rstn,grant,live,
    input wire head_valid,head_seqn,
    input wire [143:0] head_data,
    output wire take,
    input wire consume,
    input wire [31:0] token,
    output wire valid,out_seqn,
    output wire [143:0] out_data,
    output wire [31:0] ticket,epoch,completed,
    output wire linked
);
    wire resetn=axi_rstn && radio_rstn && grant;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] radio_run,axi_run;
    always @(posedge radio_clk or negedge resetn)
        if(!resetn) radio_run<=0; else radio_run<={radio_run[0],1'b1};
    always @(posedge axi_clk or negedge resetn)
        if(!resetn) axi_run<=0; else axi_run<={axi_run[0],1'b1};

    reg online,online_ack,dropped,offer,taken,ack,present;
    reg [144:0] held,published;
    reg [31:0] serial,generation,receipt;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] online_sync,online_ack_sync;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] offer_sync,taken_sync,ack_sync;
    assign linked=radio_run[1] && live && online && online_ack_sync[1] && !dropped;
    wire capture=linked && !offer && !taken && !ack_sync[1] && head_valid;
    assign take=linked && offer && ack_sync[1] && head_valid;
    always @(posedge radio_clk)
        if(capture) held<={head_seqn,head_data};
    always @(posedge radio_clk or negedge radio_run[1]) begin
        if(!radio_run[1]) begin
            online<=0;online_ack_sync<=0;dropped<=0;
            ack_sync<=0;offer<=0;taken<=0;
        end else begin
            online_ack_sync<={online_ack_sync[0],online_ack};
            ack_sync<={ack_sync[0],ack};
            if(!online) begin
                if(live && !online_ack_sync[1] && !ack_sync[1]) online<=1;
            end else if(!live || dropped) begin
                if(online_ack_sync[1]) begin online<=0;dropped<=0;end
                else dropped<=1;
            end
            if(!linked) begin offer<=0;taken<=0;end
            else if(take) begin offer<=0;taken<=1;end
            else if(!ack_sync[1]) begin
                taken<=0;
                if(capture) offer<=1;
            end
        end
    end

    wire opening=axi_run[1] && online_sync[1] && !online_ack;
    wire active=axi_run[1] && online_sync[1] && online_ack;
    wire publish=active && offer_sync[1] && !taken_sync[1] && !ack && !present;
    assign valid=active && present;
    assign ticket=valid ? serial : 32'd0;
    assign epoch=active ? generation : 32'd0;
    assign completed=active ? receipt : 32'd0;
    assign {out_seqn,out_data}=valid ? published : 145'd0;
    always @(posedge axi_clk) begin
        if(!axi_rstn) begin serial<=0;generation<=0;end
        else begin
            if(opening) generation<=generation==32'hffffffff ? 32'd1 : generation+1'b1;
            if(publish) serial<=serial==32'hffffffff ? 32'd1 : serial+1'b1;
        end
        if(publish) published<=held;
    end
    always @(posedge axi_clk or negedge axi_run[1]) begin
        if(!axi_run[1]) begin
            online_sync<=0;online_ack<=0;receipt<=0;
            offer_sync<=0;taken_sync<=0;ack<=0;present<=0;
        end else begin
            online_sync<={online_sync[0],online};
            offer_sync<={offer_sync[0],offer};
            taken_sync<={taken_sync[0],taken};
            if(online_sync[1]) online_ack<=1;
            else if(!offer_sync[1] && !taken_sync[1] && !ack) online_ack<=0;
            if(!active) begin ack<=0;present<=0;receipt<=0;end
            else if(ack && taken_sync[1] && !offer_sync[1]) begin
                ack<=0;receipt<=serial;
            end else if(valid && consume && token==serial) begin
                ack<=1;present<=0;
            end else if(publish) present<=1;
        end
    end
endmodule
`default_nettype wire
