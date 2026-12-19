`timescale 1ns/1ps
module obc_ccm_format(
    input wire [63:0] iv,
    input wire [35:0] counter,
    input wire direction,
    input wire [2:0] lt_addr,
    input wire [3:0] packet_type,
    input wire [1:0] llid,
    input wire [4:0] length,
    output wire ok,
    output wire [127:0] b0, b1, a0
);
    wire continuation = (llid==1 && length==0);
    wire [103:0] nonce = {
        counter[7:0],counter[15:8],counter[23:16],counter[31:24],
        2'b00,direction,continuation,counter[35:32],
        iv[7:0],iv[15:8],iv[23:16],iv[31:24],
        iv[39:32],iv[47:40],iv[55:48],iv[63:56]
    };
    assign ok = lt_addr!=0 && llid!=0 &&
                ((packet_type==3 && length<=17) || (packet_type==4 && length<=27));
    assign b0 = ok ? {8'h49,nonce,11'b0,length} : 128'b0;
    assign b1 = ok ? {9'b0,packet_type,lt_addr,6'b0,llid,104'b0} : 128'b0;
    assign a0 = ok ? {8'h01,nonce,16'b0} : 128'b0;
endmodule
