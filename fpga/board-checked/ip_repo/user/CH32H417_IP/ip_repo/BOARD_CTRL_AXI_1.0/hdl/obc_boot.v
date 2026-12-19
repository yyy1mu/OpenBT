`timescale 1ns/1ps
module obc_boot(input wire clk,rst,output wire [31:0] status,
    input wire ready,keyed,done,ok,input wire [215:0] result,input wire [31:0] auth,
    output wire wipe,load,start,decrypt,output wire [127:0] key,output wire [63:0] iv,
    output wire [35:0] counter,output wire direction,output wire [13:0] fields,
    output wire [215:0] body,output wire [31:0] check_mic);
    localparam FETCH=0, LOAD=1, SEND=2, CHECK=3, ERASE=4, DRAIN=5, FINISH=6;
    reg [2:0] state;
    reg [3:0] vector, fault;
    reg [1:0] op;
    reg [11:0] elapsed, longest;
    reg [719:0] sample;
    assign wipe = rst || state==ERASE;
    assign load = state==LOAD && ready;
    assign start = state==SEND && ready && keyed;
    wire [215:0] plain = sample[463:248];
    wire [215:0] cipher = sample[247:32];
    wire [31:0] mic = sample[31:0];
    wire finished = state==FINISH;
    assign status = {8'hc6,finished,finished && fault==0,vector,op,fault,longest};
    always @(posedge clk) begin
        if(rst || state==ERASE) sample<=0;
        else if(state==FETCH) case(vector)
            4'd0: sample <= 720'h8967896789678967452345234523452366778899aabbccdd0000005e30a709c000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000010a2ddc5;
            4'd1: sample <= 720'h8967896789678967452345234523452366778899aabbccdd0000005e30a709c868696a6b6c6d6e6f00000000000000000000000000000000000000b0ae898a6e6864d400000000000000000000000000000000000000b1d8a011;
            4'd2: sample <= 720'h8967896789678967452345234523452366778899aabbccdd0000005e30a749c868696a6b6c6d6e6f00000000000000000000000000000000000000f4e09ce4df769ada0000000000000000000000000000000000000059cfe237;
            4'd3: sample <= 720'hce2ad11ba11456bdbd9d8b1f848322fc82b8b7275bf9276900005ed9df4a89d186126da5dbb391649ba1cac460917233050000000000000000000039b85fc8563749927ff047d6402bcc7cf900000000000000000000c62c327c;
            4'd4: sample <= 720'hce2ad11ba11456bdbd9d8b1f848322fc82b8b7275bf9276900005ed9df4ac9d186126da5dbb391649ba1cac460917233050000000000000000000043fb6250b5ad97d7d6caa358ff265c0eb3000000000000000000000e4cfd0b;
            4'd5: sample <= 720'h7b04934fd9d25294ef1a014da094f0b574ca58e8b136986f00003133fbc58a549bb3a2bddd043b3a904cc2470a1d545fb2095e3d0000000000000034fa8cd8173d201c7882541443938481349b2fd00000000000000038004b33;
            4'd6: sample <= 720'h7b04934fd9d25294ef1a014da094f0b574ca58e8b136986f00003133fbc5ca549bb3a2bddd043b3a904cc2470a1d545fb2095e3d0000000000000019bb8e018a07b68dd86f7cdd3efdfc88a9562b1b00000000000000982630f2;
            4'd7: sample <= 720'h7b04934fd9d25294ef1a014da094f0b574ca58e8b136986f00003133fbc58a5b8f11d05ee0e749b5eeda42f92b18450295388ce5872916b4bf72602058fe3b2ade52930614d4aa629695dc13aafd082b50d708838299f9aae3a3;
            4'd8: sample <= 720'h7b04934fd9d25294ef1a014da094f0b574ca58e8b136986f00003133fbc5ca5b8f11d05ee0e749b5eeda42f92b18450295388ce5872916b4bf72600d19fce2b7e4c402a6f9fc631ff8edd58e67f9c35546f1d7c91bbfa5fb0f2f;
            default: sample<=0;
        endcase
    end
    assign key=sample[719:592];
    assign iv=sample[591:528];
    assign {counter,direction,fields}=sample[514:464];
    assign decrypt=op!=0;
    assign body=decrypt ? cipher : plain;
    assign check_mic=op==2 ? mic^32'd1 : mic;
    wire correct = op==0 ? (ok && result==cipher && auth==mic) :
                   op==1 ? (ok && result==plain && auth==0) :
                           (!ok && result==0 && auth==0);
    always @(posedge clk) begin
        if(rst) begin
            vector<=0;
            op<=0;
            fault<=0;
            longest<=0;
            elapsed<=0;
            state<=FETCH;
        end else if(state!=FINISH) begin
            elapsed<=elapsed+1'b1;
            if(elapsed>=1500) begin
                fault<=state==DRAIN ? 4'd3 : 4'd1;
                state<=ERASE;
                elapsed<=0;
            end else case(state)
                FETCH: state<=LOAD;
                LOAD: if(load) begin state<=SEND; elapsed<=0; end
                SEND: if(start) begin state<=CHECK; elapsed<=0; end
                CHECK: if(done) begin
                    elapsed<=0;
                    if(elapsed>longest) longest<=elapsed;
                    if(!correct) begin fault<=2; state<=ERASE; end
                    else if(op<2) begin op<=op+1'b1; state<=SEND; end
                    else if(vector==8) state<=ERASE;
                    else begin vector<=vector+1'b1; op<=0; state<=FETCH; end
                end
                ERASE: begin state<=DRAIN; elapsed<=0; end
                DRAIN: if(ready && !keyed) state<=FINISH;
                default: begin state<=ERASE; fault<=4; elapsed<=0; end
            endcase
        end
    end
endmodule

