`timescale 1ns/1ps
module br_id1_observer(
    input wire clk,rst_n,enable,active,request,ready,drain,done,last,issued,word_valid,
    input wire [1:0] failure,
    output reg [31:0] diag
);
    localparam [2:0] COMPLETE=3'd1, CANCELLED=3'd5;
    reg enabled_q,active_q,word_q,prev_enable,pending,frozen;
    reg [1:0] failure_q;
    reg [5:0] flags_q,seen;
    reg [11:0] count;
    reg [7:0] number;
    always @(posedge clk) begin
        enabled_q<=rst_n && enable;
        active_q<=rst_n && enable && active;
        word_q<=word_valid;
        flags_q<={request,ready,drain,done,last,issued};
        failure_q<=failure;
    end
    wire [7:0] attempt=(&number) ? number : number+1'b1;
    wire [5:0] flags=seen | flags_q;
    wire [11:0] samples=word_q && !(&count) ? count+1'b1 : count;
    wire terminal=flags_q[2] || (|failure_q);
    wire [2:0] outcome=flags_q[2] ? COMPLETE : {1'b0,failure_q}+3'd1;
    always @(posedge clk) begin
        if(!rst_n) begin
            prev_enable<=0;pending<=0;frozen<=0;number<=0;
            count<=0;seen<=0;diag<=0;
        end else begin
            prev_enable<=enabled_q;
            if(enabled_q && !prev_enable) diag<=0;
            if(!enabled_q) begin frozen<=0;number<=0;end
            if(active_q && !frozen && !terminal) begin
                pending<=1;seen<=flags;count<=samples;
            end else begin
                pending<=0;seen<=0;count<=0;
            end
            if(active_q && !frozen && terminal) begin
                diag<={attempt,outcome,flags,3'd0,samples};
                frozen<=outcome!=COMPLETE;
                number<=attempt;
            end else if(pending && !active_q) begin
                diag<={attempt,CANCELLED,seen,3'd0,count};
                frozen<=enabled_q;
            end
        end
    end
endmodule
