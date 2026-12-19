`timescale 1ns/1ps
module obc_aes128(
    input wire clk, wipe, load,
    input wire [127:0] key,
    input wire start,
    input wire [127:0] block,
    output wire ready,
    output reg keyed, valid,
    output reg [127:0] result
);
    localparam CLEAR=0, IDLE=1, EXPAND=2, RUN=3;
    reg [1:0] mode;
    reg [2:0] phase;
    reg [5:0] index;
    reg [7:0] rcon;
    reg [127:0] initial_key, state;
    reg [95:0] columns;
    (* ram_style="distributed" *) reg [31:0] rk[0:39];
    assign ready = mode==IDLE && !wipe;

    function [7:0] xt;
        input [7:0] a;
        begin xt={a[6:0],1'b0} ^ (8'h1b & {8{a[7]}}); end
    endfunction
    function [31:0] mix;
        input [31:0] w;
        reg [7:0] a,b,c,d,t;
        begin
            {a,b,c,d}=w;
            t=a^b^c^d;
            mix={a^t^xt(a^b),b^t^xt(b^c),c^t^xt(c^d),d^t^xt(d^a)};
        end
    endfunction
    reg [31:0] src;
    always @* begin
        case(phase)
            0: src={state[127:120],state[87:80],state[47:40],state[7:0]};
            1: src={state[95:88],state[55:48],state[15:8],state[103:96]};
            2: src={state[63:56],state[23:16],state[111:104],state[71:64]};
            3: src={state[31:24],state[119:112],state[79:72],state[39:32]};
            default: src=0;
        endcase
        if(mode==EXPAND) src={state[23:0],state[31:24]};
        if(mode==CLEAR) src=0;
    end
    wire [31:0] sub;
    obc_sbox4 box(clk,src,sub);
    wire [31:0] word=state[127:96] ^ (phase==1 ? sub^{rcon,24'b0} : state[31:0]);
    wire [31:0] col=(index>=36 ? sub : mix(sub)) ^ rk[index];
    always @(posedge clk) begin
        if(mode==CLEAR || (!wipe && mode==EXPAND && phase!=0))
            rk[index] <= mode==CLEAR ? 0 : word;
    end
    always @(posedge clk) begin
        valid<=0;
        result<=0;
        if(wipe) begin
            mode<=CLEAR;
            keyed<=0;
            initial_key<=0;
            state<=0;
            columns<=0;
            if(mode==CLEAR) index<=index==39 ? 6'd39 : index+1'b1;
            else index<=0;
            phase<=0;
            rcon<=0;
        end else case(mode)
            CLEAR: begin
                if(index==39) begin index<=0; mode<=IDLE; end
                else index<=index+1'b1;
            end
            IDLE: begin
                if(load) begin
                    mode<=EXPAND;
                    initial_key<=key;
                    state<=key;
                    rcon<=1;
                    keyed<=0;
                end else if(start && keyed) begin
                    mode<=RUN;
                    state<=block^initial_key;
                end
            end
            EXPAND,RUN: begin
                if(phase==0) phase<=1;
                else begin
                    index<=index+1'b1;
                    phase<=phase+1'b1;
                    if(mode==EXPAND) state<={state[95:0],word};
                    else columns<={columns[63:0],col};
                    if(phase==4) begin
                        phase<=0;
                        if(mode==EXPAND) rcon<=xt(rcon);
                        else state<={columns,col};
                    end
                    if(index==39) begin
                        mode<=IDLE;
                        index<=0;
                        state<=0;
                        columns<=0;
                        if(mode==EXPAND) keyed<=1;
                        else begin valid<=1; result<={columns,col}; end
                    end
                end
            end
        endcase
    end
endmodule
