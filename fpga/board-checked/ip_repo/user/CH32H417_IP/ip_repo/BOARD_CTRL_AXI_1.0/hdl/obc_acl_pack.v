module obc_acl_pack(input wire dh1,input wire [215:0] cipher,input wire [31:0] mic,input wire [4:0] length,input wire [1:0] llid,input wire flow,output wire [255:0] frame);
 reg [247:0] bytes_out;
 integer i;
 always @* begin
    bytes_out=0;
    for(i=0;i<27;i=i+1)
        if(i<length) bytes_out[i*8+:8]=cipher[215-i*8-:8];
    if(length<=27) bytes_out[length*8+:32]={mic[7:0],mic[15:8],mic[23:16],mic[31:24]};
 end
 wire legal=dh1 ? (llid==1 || llid==2) && length<=27 : llid!=0 && length<=17;
 assign frame=legal ? {bytes_out,length,flow,llid} : 256'd0;
endmodule
