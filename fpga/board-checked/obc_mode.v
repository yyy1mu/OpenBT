`timescale 1ns/1ps
`default_nettype none
module obc_mode #(parameter integer TIMEOUT=1024)(
 input wire clk,rst_n,cancel,request,drained,link_encrypted,packet_encrypted,control_only,task_valid,
 input wire owned,rf_ready,time_valid,tx_slot,safe,session_valid,packet_ready,
 input wire [2:0] target,
 input wire [31:0] task_epoch,packet_epoch,task_id,packet_id,iq,
 output reg [2:0] mode,
 output reg [31:0] epoch,
 output reg accepted,busy,done,error,
 output wire ready,mute,rx_enable,
 output wire [31:0] dac
);
 localparam [2:0] IDLE=0, BR_PLAIN=3, BR_ENCRYPTED=4;
 localparam integer WIDTH=TIMEOUT>1 ? $clog2(TIMEOUT) : 1;
 reg [WIDTH-1:0] wait_count;
 reg [2:0] pending;
 wire compatible=(pending<BR_PLAIN) ||
                 (pending==BR_PLAIN && !link_encrypted) ||
                 (pending==BR_ENCRYPTED && link_encrypted);
 assign ready=rst_n && !busy && !cancel;
 wire flush=cancel || busy || request;
 wire entering=mode==BR_PLAIN && (busy ? pending==BR_ENCRYPTED : request && target==BR_ENCRYPTED);
 assign rx_enable=rst_n && !cancel && ((!flush && mode!=IDLE && mode<=BR_ENCRYPTED) || entering);
 always @(posedge clk or negedge rst_n) begin
     if (!rst_n) begin
         mode<=IDLE;
         pending<=IDLE;
         epoch<=0;
         accepted<=0;
         busy<=0;
         done<=0;
         error<=0;
         wait_count<=0;
     end else begin
         accepted<=0;
         done<=0;
         error<=0;
         if (cancel) begin
             mode<=IDLE;
             busy<=0;
             error<=busy;
         end else if (mode==BR_ENCRYPTED && (!link_encrypted || (request && target==BR_PLAIN))) begin
             mode<=IDLE;
             busy<=0;
             error<=1;
         end else if (busy && pending==BR_ENCRYPTED && !link_encrypted) begin
             mode<=IDLE;
             busy<=0;
             error<=1;
         end else if (busy) begin
             if (drained && !task_valid) begin
                 busy<=0;
                 if (compatible) begin
                     mode<=pending;
                     done<=1;
                 end else begin mode<=IDLE;error<=1;end
             end else if (wait_count==TIMEOUT-1) begin
                 mode<=IDLE;
                 busy<=0;
                 error<=1;
             end else wait_count<=wait_count+1'b1;
         end else if (request) begin
             mode<=IDLE;
             if (target<=BR_ENCRYPTED && !(&epoch) &&
                 (target!=BR_ENCRYPTED || (entering && link_encrypted))) begin
                 if(entering) mode<=BR_PLAIN;
                 accepted<=1;
                 busy<=1;
                 pending<=target;
                 epoch<=epoch+1'b1;
                 wait_count<=0;
             end else error<=1;
         end
     end
 end
 wire current_packet=packet_ready && task_id==packet_id && task_epoch==epoch && packet_epoch==epoch;
 obc_tx_guard guard(.clk(clk),.rst_n(rst_n),.cancel(flush),.mode(mode),.task_valid(task_valid),
 .owned(owned),.rf_ready(rf_ready),.time_valid(time_valid),.tx_slot(tx_slot),.safe(safe),
 .session_valid(session_valid),.packet_ready(current_packet),.link_encrypted(link_encrypted),
 .packet_encrypted(packet_encrypted),.control_only(control_only),.iq(iq),.dac(dac),.mute(mute));
endmodule
`default_nettype wire
