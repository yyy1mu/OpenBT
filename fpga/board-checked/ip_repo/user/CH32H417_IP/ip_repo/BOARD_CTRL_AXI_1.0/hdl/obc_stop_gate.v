`timescale 1ns/1ps
`default_nettype none
module obc_stop_gate(
 input wire clk,reset,live,request,taken,commit,pass,accepted,
 input wire [31:0] epoch,
 input wire [13:0] tx_fields,rx_fields,
 input wire [15:0] tx_head,
 input wire [7:0] rx_op,
 output wire [1:0] auth,
 input wire resumed,output wire stopped,fault
);
 localparam IDLE=3'd0,DRAIN=3'd1,REPLY=3'd2,WAIT_STOP=3'd3,HELD=3'd4,FAILED=3'd5,RESUME=3'd6;
 reg [2:0] state,lt;
 reg [31:0] bound_epoch;
 wire active=live && !reset;
 wire lmp=rx_fields[6:5]==3 && rx_fields[4:0]!=0;
 wire pause_req=lmp && rx_fields[10:0]=={4'd3,2'd3,5'd17} && rx_op==8'd132 && |rx_fields[13:11];
 wire pause_tx=tx_fields=={lt,4'd3,2'd3,5'd2} && tx_head==16'hfe17;
 wire match=epoch!=0 && bound_epoch==epoch && lt==rx_fields[13:11];
 wire stop_req=lmp && rx_op[7:1]==7'd18;
 wire legal=match && (state==WAIT_STOP || (state==REPLY && commit)) &&
            rx_fields[10:0]=={4'd3,2'd3,5'd1} && rx_op==8'd36 && !request;
 assign auth=active && pass && legal ? 2'b10 : 2'b00;
 wire resume_tx=state==HELD && resumed && tx_fields=={lt,4'd3,2'd3,5'd2} && tx_head==16'h0611;
 assign stopped=active && (state==HELD || state==RESUME) && bound_epoch==epoch;
 assign fault=active && (state==FAILED || !epoch || (state!=IDLE && epoch!=bound_epoch) ||
              (pass && stop_req && !legal) || (request && state>=REPLY && !resume_tx) ||
              (pass && pause_req && state!=IDLE));
 always @(posedge clk)begin
   if(!active)begin state<=IDLE;lt<=0;bound_epoch<=0;end
   else if(fault)state<=FAILED;
   else if(accepted && auth[1])state<=HELD;
   else case(state)
     IDLE:if(accepted && pass && pause_req)begin
       lt<=rx_fields[13:11];bound_epoch<=epoch;state<=DRAIN;
     end
     DRAIN:if(taken && pause_tx)state<=REPLY;
     REPLY:if(commit)state<=WAIT_STOP;
     HELD:if(taken && resume_tx)state<=RESUME;
     RESUME:if(commit)state<=IDLE;
     default:state<=state;
   endcase
 end
endmodule
`default_nettype wire
