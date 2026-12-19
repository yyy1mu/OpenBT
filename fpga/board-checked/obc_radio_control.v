`timescale 1ns/1ps
`default_nettype none
module obc_radio_control(input wire grant,rx_enable,live,input wire [2:0] mode,
 output wire cancel,run,plain,secure,session);
 assign cancel=!grant;
 assign run=grant && rx_enable && mode>=1 && mode<=4;
 assign plain=run && mode==3 && !live;
 assign secure=run && mode==4 && live;
 assign session=plain || secure;
endmodule
`default_nettype wire
