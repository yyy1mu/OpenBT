`timescale 1ns/1ps
`default_nettype none
module obc_rx_fifo(
 input wire wc,rc,wrst,rrst,push,
 input wire [383:0] record,
 output wire ready,valid,
 output wire [3:0] index,
 output wire [31:0] word,
 input wire pop
);
 (* ram_style="block" *) reg [31:0] ram[0:255];
 reg [4:0] wp,rp,wgray,rgray;
 (* ASYNC_REG="TRUE" *) reg [4:0] w1,w2,r1,r2;
 reg [3:0] wi,ri;
 reg [351:0] tail;
 reg [7:0] mem_wa,mem_ra;
 reg [31:0] mem_data,word_out;
 reg mem_we=0,mem_re=0;
 reg fetching,held;
 wire [4:0] rn=rp+1'b1;
 assign ready=!wrst && wi==0 && (wp^(wp>>1))!={~r2[4:3],r2[2:0]};
 wire start=ready && push;
 wire read_word=!rrst && !fetching && !held && rgray!=w2;
 assign valid=!rrst && held;
 assign word=valid ? word_out : 32'd0;
 assign index=ri;
 always @(posedge wc)begin
    mem_we<=start || (!wrst && wi!=0);
    mem_wa<={wp[3:0],wi};mem_data<=start ? record[383:352] : tail[351:320];
 end
 always @(posedge rc)begin
    mem_re<=read_word;mem_ra<={rp[3:0],ri};
 end
 always @(posedge wc) if(mem_we)ram[mem_wa]<=mem_data;
 always @(posedge rc) if(mem_re)word_out<=ram[mem_ra];
 always @(posedge wc or posedge wrst)begin
    if(wrst)begin wp<=0;wgray<=0;r1<=0;r2<=0;wi<=0;tail<=0;end
    else begin
       r1<=rgray;r2<=r1;
       wgray<=wp^(wp>>1);
       if(start)begin tail<=record[351:0];wi<=1;end
       else if(wi!=0)begin
          tail<={tail[319:0],32'd0};
          if(wi==11)begin wp<=wp+1'b1;wi<=0;end
          else wi<=wi+1'b1;
       end
    end
 end
 always @(posedge rc or posedge rrst)begin
    if(rrst)begin rp<=0;rgray<=0;w1<=0;w2<=0;ri<=0;fetching<=0;held<=0;end
    else begin
       w1<=wgray;w2<=w1;fetching<=read_word;
       if(fetching)held<=1;
       if(valid && pop)begin
          held<=0;
          if(ri==11)begin ri<=0;rp<=rn;rgray<=rn^(rn>>1);end
          else ri<=ri+1'b1;
       end
    end
 end
endmodule
`default_nettype wire
