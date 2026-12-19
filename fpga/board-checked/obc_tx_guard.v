`timescale 1ns/1ps
`default_nettype none
module obc_tx_guard(
 input wire clk,rst_n,cancel,owned,rf_ready,task_valid,time_valid,tx_slot,safe,packet_ready,session_valid,
 input wire [2:0] mode,
 input wire link_encrypted,packet_encrypted,control_only,
 input wire [31:0] iq,
 output wire [31:0] dac,
 output wire mute
);
 localparam [2:0] BR_PLAIN=3'd3, BR_ENCRYPTED=3'd4;
 reg [2:0] issued_mode;
 reg armed;
 wire plain=(mode==BR_PLAIN) && !link_encrypted && !packet_encrypted;
 wire encrypted=(mode==BR_ENCRYPTED) && link_encrypted && (packet_encrypted ^ control_only);
 wire permit=rst_n && !cancel && owned && rf_ready && time_valid && tx_slot && safe &&
             packet_ready && session_valid && (plain || encrypted);
 always @(posedge clk or negedge rst_n) begin
     if (!rst_n) begin
         armed<=0;
         issued_mode<=0;
     end else if (cancel) begin
         armed<=0;
     end else if (!task_valid) begin
         armed<=1;
         issued_mode<=mode;
     end else if (!permit || issued_mode!=mode) begin
         armed<=0;
     end
 end
 assign mute=!(armed && task_valid && permit && issued_mode==mode);
 assign dac=mute ? 32'd0 : iq;
endmodule
`default_nettype wire
