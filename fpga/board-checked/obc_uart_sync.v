`timescale 1ns/1ps
`default_nettype none
module obc_uart_sync(input wire clk, input wire serial_in, output wire serial_out);
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] rx_sync=2'b11;
    always @(posedge clk) rx_sync <= {rx_sync[0],serial_in};
    assign serial_out=rx_sync[1];
endmodule
`default_nettype wire
