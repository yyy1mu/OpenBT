`timescale 1ns/1ps
`default_nettype none
module br_task_guard #(parameter integer WATCHDOG_CYCLES=100000000, ASYNC_REVOKE=0) (
    input wire axi_clk, axi_rstn, start, stop, renew,
    input wire [31:0] token,
    input wire radio_clk, radio_rstn, radio_released,
    output reg axi_grant, radio_enable,
    output reg [31:0] task_id,
    output wire ready, radio_active, diag_permit,
    output reg expired,
    output wire radio_id_valid, output wire [31:0] radio_id
);
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [31:0] id_meta,id_sync;
    reg [31:0] id_sample;
    reg [2:0] id_age;
    always @(posedge radio_clk or negedge radio_rstn) begin
        if (!radio_rstn) begin
            id_meta<=0;
            id_sync<=0;
            id_sample<=0;
            id_age<=0;
        end else begin
            id_meta<=task_id;
            id_sync<=id_meta;
            id_sample<=id_sync;
            id_age<=radio_enable ? {id_age[1:0],1'b1} : 3'b0;
        end
    end
    assign radio_id_valid=radio_enable && id_age[2] && id_sample!=0 && id_sample==id_sync;
    assign radio_id=id_sample;
    localparam integer WIDTH=WATCHDOG_CYCLES>1 ? $clog2(WATCHDOG_CYCLES+1) : 1;
    reg [WIDTH-1:0] remaining;
    reg release_req, release_ack, radio_initialized;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] release_sync;
    wire permit;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] ack_sync, initialized_sync, active_sync;
    assign radio_active=active_sync[1];
    reg task_seen;
    always @(posedge axi_clk or negedge axi_rstn)
        if (!axi_rstn) task_seen <= 0;
        else if (ready && start && !stop) task_seen <= 1;
    assign diag_permit=axi_rstn && !start && !axi_grant && (!task_seen || ready);
    assign ready=(WATCHDOG_CYCLES>0) && initialized_sync[1] && !axi_grant &&
                 !release_req && !ack_sync[1] && !radio_active;

    generate if (ASYNC_REVOKE) begin : revocable_grant
        assign permit=radio_released;
        always @(posedge radio_clk or negedge radio_released)
            if (!radio_released) radio_enable <= 0;
            else radio_enable <= radio_initialized && !release_sync[1];
    end else begin : clocked_grant
        (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] grant_sync;
        assign permit=grant_sync[1];
        always @(posedge radio_clk or negedge radio_rstn) begin
            if (!radio_rstn) begin grant_sync <= 0; radio_enable <= 0; end
            else begin
                grant_sync <= {grant_sync[0],axi_grant};
                radio_enable <= radio_initialized && grant_sync[1] && !release_sync[1];
            end
        end
    end endgenerate
    always @(posedge radio_clk or negedge radio_rstn) begin
        if (!radio_rstn) begin
            release_sync<=0; radio_initialized<=0; release_ack<=0;
        end else begin
            release_sync<={release_sync[0],release_req};
            if (release_sync[1] && !permit && !radio_enable) begin
                release_ack<=1;
                radio_initialized<=1;
            end else if (!release_sync[1]) release_ack<=0;
        end
    end

    always @(posedge axi_clk or negedge axi_rstn) begin
        if (!axi_rstn) begin
            ack_sync<=0; initialized_sync<=0; active_sync<=0;
            release_req<=1; axi_grant<=0; task_id<=0; remaining<=0; expired<=0;
        end else begin
            ack_sync<={ack_sync[0],release_ack};
            initialized_sync<={initialized_sync[0],radio_initialized};
            active_sync<={active_sync[0],radio_enable};
            if (!initialized_sync[1]) begin
                axi_grant<=0; release_req<=1; remaining<=0;
            end else if (release_req) begin
                if (ack_sync[1]) release_req<=0;
            end else if (axi_grant) begin
                if (stop || remaining==1) begin
                    axi_grant<=0; release_req<=1; remaining<=0; expired<=!stop;
                end else if (renew && token==task_id) remaining<=WATCHDOG_CYCLES;
                else remaining<=remaining-1'b1;
            end else if (ready && start && !stop) begin
                axi_grant<=1; expired<=0; remaining<=WATCHDOG_CYCLES;
                task_id<=task_id==32'hffffffff ? 32'd1 : task_id+1'b1;
            end
        end
    end
endmodule
`default_nettype wire
