`timescale 1ns/1ps
`default_nettype none
module obc_tx_fifo(input wire wc,rc,flush,put,input wire [31:0] data,input wire abort_word,
 output wire ready,offer,output wire [31:0] epoch,id,output wire [13:0] fields,output wire [215:0] payload,input wire taken,discard,output wire [3:0] word_index,output wire clearing,read_reset);
 (* ASYNC_REG="TRUE" *) reg [2:0] wrst,rrst;
 always @(posedge wc or posedge flush) if(flush) wrst<=7;else wrst<={wrst[1:0],1'b0};
 always @(posedge rc or posedge flush) if(flush) rrst<=7;else rrst<={rrst[1:0],1'b0};
 (* ram_style="block" *) reg [31:0] ram[0:255];
 reg [4:0] wp,rp,wgray,rgray;
 (* ASYNC_REG="TRUE" *) reg [4:0] w1,w2,r1,r2;
 reg [3:0] wi,ri;
 reg [31:0] word_out;
 reg [319:0] frame;
 reg pending,valid;
 wire [4:0] wn=wp+1'b1,rn=rp+1'b1;
 assign word_index=wi;
 assign clearing=wrst[2];
 assign read_reset=rrst[2];
 assign ready=!wrst[2] && (wp^(wp>>1))!={~r2[4:3],r2[2:0]};
 assign offer=!rrst[2] && valid;
 assign epoch=frame[319:288];assign id=frame[287:256];assign fields=frame[229:216];assign payload=frame[215:0];
 wire write_word=ready && put && !abort_word;
 wire read_word=!rrst[2] && !valid && rgray!=w2 && ri<10;
 reg [7:0] mem_wa,mem_ra;
 reg [31:0] mem_data;
 reg mem_we=0,mem_re=0;
 reg fetching;
 always @(posedge wc)begin
   mem_we<=write_word;mem_wa<={wp[3:0],wi};mem_data<=data;
 end
 always @(posedge rc)begin
   mem_re<=read_word;mem_ra<={rp[3:0],ri};
 end
 always @(posedge wc) if(mem_we)ram[mem_wa]<=mem_data;
 always @(posedge rc) if(mem_re)word_out<=ram[mem_ra];
 always @(posedge wc or posedge wrst[2])begin
   if(wrst[2])begin wp<=0;wgray<=0;r1<=0;r2<=0;wi<=0;end
   else begin
     r1<=rgray;r2<=r1;wgray<=wp^(wp>>1);
     if(abort_word)wi<=0;
     else if(write_word)begin
       if(wi==9)begin wi<=0;wp<=wn;end
       else wi<=wi+1'b1;
     end
   end
 end
 always @(posedge rc or posedge rrst[2])begin
   if(rrst[2])begin rp<=0;rgray<=0;w1<=0;w2<=0;ri<=0;fetching<=0;pending<=0;valid<=0;frame<=0;end
   else begin
     w1<=wgray;w2<=w1;fetching<=read_word;pending<=fetching;
     if(read_word)ri<=ri+1'b1;
     if(pending)begin frame<={frame[287:0],word_out};if(ri==10 && !fetching)valid<=1;end
     if(offer && (taken || discard))begin
       rp<=rn;rgray<=rn^(rn>>1);ri<=0;valid<=0;frame<=0;
     end
   end
 end
endmodule
`default_nettype wire
