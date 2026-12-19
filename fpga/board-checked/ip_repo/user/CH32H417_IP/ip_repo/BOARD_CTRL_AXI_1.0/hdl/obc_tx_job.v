`timescale 1ns/1ps
`default_nettype none
module obc_tx_job(
 input wire clk,live,ready,offer,taken,done,ok,seqn,flow,
 input wire [2:0] lt,
 input wire [13:0] fields,
 input wire [31:0] epoch,id,result_epoch,result_id,mic,
 input wire [35:0] count,
 input wire [215:0] result,
 output wire request,submit,dh1,fault,
 output wire [4:0] meta,
 output wire [35:0] ticket,
 output wire [255:0] frame,output wire intent,present
);
 reg pending,held_seqn,held_flow;
 reg [13:0] held_fields;
 reg [31:0] held_epoch,held_id;
 reg [35:0] held_count;
 wire legal=fields[13:11]==lt && lt!=0 && fields[6:5]!=0 &&
    ((fields[10:7]==3 && fields[4:0]<=17) ||
     (fields[10:7]==4 && fields[6:5]!=3 && fields[4:0]<=27));
 assign intent=live && offer && !pending && legal;
 assign request=intent && ready;
 wire matched=pending && held_epoch==epoch && result_epoch==held_epoch && result_id==held_id &&
              held_count==count && held_seqn==seqn && held_fields[13:11]==lt;
 assign present=live && done && ok && matched;
 assign submit=present && ready;
 assign fault=live && done && !submit;
 assign dh1=held_fields[10:7]==4;
 assign meta={1'b1,held_seqn,held_fields[13:11]};
 assign ticket=held_count;
 obc_acl_pack packer(dh1,result,mic,held_fields[4:0],held_fields[6:5],held_flow,frame);
 always @(posedge clk) begin
    if(!live || done) begin
        pending<=0;held_seqn<=0;held_flow<=0;held_fields<=0;
        held_epoch<=0;held_id<=0;held_count<=0;
    end else if(taken) begin
        pending<=1;held_seqn<=seqn;held_flow<=flow;held_fields<=fields;
        held_epoch<=epoch;held_id<=id;held_count<=count;
    end
 end
endmodule
`default_nettype wire
