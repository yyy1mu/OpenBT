`timescale 1ns/1ps
module br_acl_queue (
    input wire clk, rst_n, live,
    input wire rx_valid, rx_seqn, rx_dh1,
    input wire [223:0] rx_data,
    input wire take, afh_commit, afh_seqn,
    output wire valid, seqn, dh1,
    output wire [223:0] data,
    output reg [2:0] level,
    output wire reply, ack, stored, duplicate, conflict, afh_same_seqn, accepted_once, next_payload_seqn
);
    reg [225:0] fifo [0:3];
    reg [1:0] rd_ptr, wr_ptr;
    reg last_valid, last_seqn, last_afh;
    reg [222:0] last_body;

    wire enabled = rst_n && live;
    wire [222:0] body = {rx_data[223:3],rx_data[1:0]};
    wire same_seqn = last_valid && (last_seqn == rx_seqn);
    wire pop = valid && take;

    assign accepted_once = last_valid;
    assign next_payload_seqn = !last_seqn;
    assign afh_same_seqn = enabled && last_valid && (last_seqn == afh_seqn);
    assign valid = enabled && (level != 3'd0);
    assign {dh1,seqn,data} = valid ? fifo[rd_ptr] : 226'd0;
    assign reply = enabled && rx_valid && !afh_commit;
    assign stored = reply && !same_seqn && ((level < 3'd4) || pop);
    assign duplicate = reply && same_seqn && !last_afh && (last_body == body);
    assign conflict = reply && same_seqn && !duplicate;
    assign ack = stored || duplicate;

    always @(posedge clk) begin
        if (!enabled) begin
            rd_ptr <= 2'd0;
            wr_ptr <= 2'd0;
            level <= 3'd0;
            last_valid <= 1'b0;
            last_seqn <= 1'b0;
            last_afh <= 1'b0;
        end else begin
            if (pop)
                rd_ptr <= rd_ptr + 2'd1;
            if (stored) begin
                fifo[wr_ptr] <= {rx_dh1,rx_seqn,rx_data};
                wr_ptr <= wr_ptr + 2'd1;
                last_body <= body;
            end
            if (stored && !pop)
                level <= level + 3'd1;
            else if (pop && !stored)
                level <= level - 3'd1;
            if (afh_commit || stored) begin
                last_valid <= 1'b1;
                last_seqn <= afh_commit ? afh_seqn : rx_seqn;
                last_afh <= afh_commit;
            end
        end
    end
endmodule
