`timescale 1ns/1ps
`default_nettype none
module obc_counters(
 input wire clk,reset,stop,install,
 input wire [31:0] epoch_in,tx_epoch,rx_epoch,
 input wire [35:0] tx_ticket,rx_ticket,
 input wire tx_ack,rx_accept,
 output reg [31:0] epoch,
 output reg [35:0] tx_count,rx_count,
 output reg active,
 output wire tx_commit,rx_commit,refresh,install_ready,input wire rotate
);
 reg [31:0] retired;
 assign install_ready=!reset && !stop && !active && epoch_in>retired;
 assign refresh=active && ((&tx_count) || (&rx_count));
 wire permit=active && !reset && !stop && !refresh;
 assign tx_commit=permit && tx_ack && tx_epoch==epoch && tx_ticket==tx_count;
 assign rx_commit=permit && rx_accept && rx_epoch==epoch && rx_ticket==rx_count;
 always @(posedge clk) begin
    if(reset || stop) begin
        if(reset) retired<=0;
        else if(active) retired<=epoch;
        epoch<=0;
        active<=0;
        tx_count<=0;
        rx_count<=0;
    end else if(!active) begin
        if(install && install_ready) begin
            active<=1;
            epoch<=epoch_in;
        end
    end else if(rotate)begin
        tx_count<=0;rx_count<=0;
    end else begin
        if(tx_commit) tx_count<=tx_count+1'b1;
        if(rx_commit) rx_count<=rx_count+1'b1;
    end
 end
endmodule
`default_nettype wire
