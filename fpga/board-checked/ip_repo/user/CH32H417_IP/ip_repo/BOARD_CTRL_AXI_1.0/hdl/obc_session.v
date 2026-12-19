`timescale 1ns/1ps
`default_nettype none
module obc_session #(parameter integer QUALIFIED_LOAD=0, EARLY_MATCH=0)(
 input wire clk,reset,stop,load,
 input wire [127:0] key,
 input wire [63:0] iv,
 input wire [31:0] epoch_in,
 input wire peripheral,
 output wire cleared,load_ready,live,
 input wire tx_valid,rx_valid,
 input wire [31:0] tx_epoch,rx_epoch,tx_id,rx_id,
 input wire tx_ack,rx_accept,
 input wire [31:0] ack_epoch,accept_epoch,
 input wire [35:0] ack_count,accept_count,
 output wire [31:0] epoch,
 output wire tx_commit,rx_commit,refresh,
 output wire [35:0] tx_count,rx_count,
 input wire [13:0] tx_fields,rx_fields,
 input wire [215:0] tx_data,rx_data,
 input wire [31:0] rx_mic,
 output wire tx_take,rx_take,tx_done,rx_done,ok,
 output wire [31:0] result_id,result_epoch,tag,
 output wire [215:0] result,output wire [31:0] boot_status,
 input wire rotate,input wire [63:0] next_iv,output wire rotate_ready,rotate_window
);
 wire active,core_live,core_ready,counter_ready;
 wire wipe=reset || stop;
 assign cleared=core_ready && !active && !core_live;
 assign load_ready=core_ready && counter_ready;
 wire install=load && load_ready;
 assign live=core_live && active && !refresh;
 reg tx_pending,tx_authenticated;
 wire consume_tx=tx_ack && tx_authenticated && live;
 wire consume_rx=rx_accept && rx_done && ok && live;
 wire idle;
 assign rotate_window=idle && live && !tx_pending && !tx_ack && !rx_done && (QUALIFIED_LOAD || !load);
 assign rotate_ready=rotate_window && !load && !tx_valid && !rx_valid;
 wire rotate_fire=rotate && rotate_ready;
 obc_counters ctr(clk,reset,stop,install,epoch_in,ack_epoch,accept_epoch,ack_count,accept_count,
    consume_tx,consume_rx,epoch,tx_count,rx_count,active,tx_commit,rx_commit,refresh,counter_ready,rotate_fire);
 obc_shared #(.EARLY_MATCH(EARLY_MATCH)) engine(clk,wipe,install,key,iv,epoch_in,peripheral,core_ready,core_live,
    tx_valid && live && !tx_pending,rx_valid && live,tx_epoch,rx_epoch,tx_id,rx_id,tx_count,rx_count,tx_fields,rx_fields,tx_data,rx_data,rx_mic,
    tx_take,rx_take,tx_done,rx_done,ok,result_id,result_epoch,tag,result,reset,boot_status,rotate_fire,next_iv,idle);
 always @(posedge clk) begin
    if(wipe || tx_commit || (tx_done && !ok)) begin
        tx_pending<=0;
        tx_authenticated<=0;
    end else if(tx_take) begin
        tx_pending<=1;
        tx_authenticated<=0;
    end else if(tx_done && ok) tx_authenticated<=1;
 end
endmodule
`default_nettype wire
