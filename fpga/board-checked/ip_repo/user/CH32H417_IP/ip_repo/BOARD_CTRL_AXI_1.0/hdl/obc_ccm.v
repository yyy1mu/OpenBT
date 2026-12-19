`timescale 1ns/1ps
module obc_ccm(
    input wire clk, wipe, load,
    input wire [127:0] key,
    input wire start, decrypt,
    input wire [63:0] iv,
    input wire [35:0] counter,
    input wire direction,
    input wire [2:0] lt_addr,
    input wire [3:0] packet_type,
    input wire [1:0] llid,
    input wire [4:0] length,
    input wire [215:0] body,
    input wire [31:0] mic,
    output wire ready, keyed,
    output reg done, ok,
    output reg [215:0] result,
    output reg [31:0] tag
);
    localparam IDLE=0, B0=1, B1=2, CTR1=3, MAC1=4, CTR2=5, MAC2=6, MASK=7;
    reg [2:0] phase;
    reg issue, rx;
    reg [4:0] size;
    reg [127:0] block, mac;
    reg [103:0] nonce;
    reg [15:0] aad;
    reg [215:0] data;
    reg [31:0] received;
    wire fields_ok, aes_ready, aes_valid;
    wire [127:0] b0,b1,a0,y;
    obc_ccm_format fmt(iv,counter,direction,lt_addr,packet_type,llid,length,fields_ok,b0,b1,a0);
    assign ready = phase==IDLE && aes_ready && !wipe;
    obc_aes128 aes(clk,wipe,load && ready,key,issue,block,aes_ready,keyed,aes_valid,y);
    wire second = phase==CTR2;
    wire [127:0] source = second ? {data[87:0],40'b0} : data[215:88];
    wire [127:0] transformed, plaintext;
    genvar i;
    generate for(i=0;i<16;i=i+1) begin : lanes
        wire used = second ? size>16+i : size>i;
        assign transformed[127-8*i-:8] = used ? (source[127-8*i-:8]^y[127-8*i-:8]) : 8'b0;
        assign plaintext[127-8*i-:8] = rx ? transformed[127-8*i-:8] : (used ? source[127-8*i-:8] : 8'b0);
    end endgenerate
    wire [31:0] computed = mac[127:96]^y[127:96];
    always @(posedge clk) begin
        issue<=0;
        done<=0;
        ok<=0;
        result<=0;
        tag<=0;
        if(wipe || (phase==MASK && aes_valid)) begin
            phase<=IDLE;
            block<=0;
            mac<=0;
            data<=0;
            nonce<=0;
            aad<=0;
            received<=0;
            size<=0;
            rx<=0;
            if(!wipe) begin
                done<=1;
                if(!rx || received==computed) begin
                    ok<=1;
                    result<=data;
                    if(!rx) tag<=computed;
                end
            end
        end else if(ready && start && !load) begin
            if(keyed && fields_ok) begin
                phase<=B0;
                issue<=1;
                block<=b0;
                nonce<=a0[119:16];
                aad<=b1[119:104];
                rx<=decrypt;
                received<=mic;
                size<=length;
                data[215:88]<=length==0 ? 0 : body[215:88];
                data[87:0]<=length>16 ? body[87:0] : 0;
            end else done<=1;
        end else if(aes_valid) begin
            issue<=1;
            case(phase)
                B0: begin
                    block<=y^{8'b0,aad,104'b0};
                    phase<=B1;
                end
                B1,MAC1,MAC2: begin
                    mac<=y;
                    if(phase==B1 && size!=0) begin
                        phase<=CTR1;
                        block<={8'h01,nonce,16'd1};
                    end else if(phase==MAC1 && size>16) begin
                        phase<=CTR2;
                        block<={8'h01,nonce,16'd2};
                    end else begin
                        phase<=MASK;
                        block<={8'h01,nonce,16'd0};
                    end
                end
                CTR1,CTR2: begin
                    block<=mac^plaintext;
                    if(second) begin
                        data[87:0]<=transformed[127:40];
                        phase<=MAC2;
                    end else begin
                        data[215:88]<=transformed;
                        phase<=MAC1;
                    end
                end
                default: issue<=0;
            endcase
        end
    end
endmodule
