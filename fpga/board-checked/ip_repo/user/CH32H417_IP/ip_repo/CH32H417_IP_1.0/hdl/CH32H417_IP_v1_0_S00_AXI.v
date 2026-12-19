`timescale 1ns/1ps
`default_nettype none
module CH32H417_IP_v1_0_S00_AXI #
	(
		parameter integer C_S_AXI_DATA_WIDTH	= 32,
		parameter integer C_S_AXI_ADDR_WIDTH	= 7,
		parameter integer REF_HZ = 40000000
	)
	(
        output wire			Interrupt_flag,
        input  wire         CH32H417_CLK,
        input  wire         CH32H417_CS_n,
        input  wire         CH32H417_WR_n,
        input  wire         CH32H417_RD_n,
        input  wire         CH32H417_OE_n,
        input  wire         CH32H417_EOP_n,
        input  wire [1:0]   CH32H417_SEL,
        inout  wire [31:0]  CH32H417_DATA,
        output wire         CH32H417_RDNE,
        output wire         CH32H417_WRNF,

        input  wire         adc_clk,
		input  wire [15:0]  adc_data_i0,
		input  wire [15:0]  adc_data_q0,
		input  wire [15:0]  adc_data_i1,
		input  wire [15:0]  adc_data_q1,
		input  wire         adc_valid_0,
		input  wire         adc_valid_1,
		input  wire         adc_enable_0,
		input  wire         adc_enable_1,

        input  wire         dac_clk,
        input  wire [15:0]  dac_data_i0,
        input  wire [15:0]  dac_data_q0,
        input  wire [15:0]  dac_data_i1,
        input  wire [15:0]  dac_data_q1,
        input  wire         dac_valid_0,
        input  wire         dac_valid_1,
        input  wire         dac_enable_0,
        input  wire         dac_enable_1,
        output wire [15:0]  dac_data_i0_out,
        output wire [15:0]  dac_data_q0_out,
        output wire [15:0]  dac_data_i1_out,
        output wire [15:0]  dac_data_q1_out,

        input  wire         pps_ext,
        input  wire         ref_clk_in,
        output wire [63:0]  time_now_out,
        output wire         time_valid_out,
        output wire         sample_strobe_out,
		output wire         iq_transport_idle,
        input  wire         hop_tx_blank,

		input wire  S_AXI_ACLK,
		input wire  S_AXI_ARESETN,
		input wire [C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
		input wire [2 : 0] S_AXI_AWPROT,
		input wire  S_AXI_AWVALID,
		output wire  S_AXI_AWREADY,
		input wire [C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
		input wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
		input wire  S_AXI_WVALID,
		output wire  S_AXI_WREADY,
		output wire [1 : 0] S_AXI_BRESP,
		output wire  S_AXI_BVALID,
		input wire  S_AXI_BREADY,
		input wire [C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
		input wire [2 : 0] S_AXI_ARPROT,
		input wire  S_AXI_ARVALID,
		output wire  S_AXI_ARREADY,
		output wire [C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
		output wire [1 : 0] S_AXI_RRESP,
		output wire  S_AXI_RVALID,
		input wire  S_AXI_RREADY,
		output wire time_discontinuous_out
	);
assign CH32H417_DATA=32'bz;
assign {CH32H417_RDNE,CH32H417_WRNF,Interrupt_flag}=0;
assign {dac_data_i0_out,dac_data_q0_out,dac_data_i1_out,dac_data_q1_out}=0;
wire clk = S_AXI_ACLK;
wire rstn = S_AXI_ARESETN;
wire sample = adc_valid_0 | adc_valid_1;
(* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [2:0] radio_release;
always @(posedge adc_clk or negedge rstn)
    if (!rstn) radio_release <= 0;
    else radio_release <= {radio_release[1:0],1'b1};
wire radio_rstn = radio_release[2];
reg [63:0] ticks;
reg prev,qualified,discontinuity;
reg [4:0] alternating;
wire bad = prev == sample;
assign sample_strobe_out = sample;
assign time_now_out = ticks;
assign time_valid_out = qualified;
assign time_discontinuous_out = discontinuity;
always @(posedge adc_clk or negedge radio_rstn) begin
    if (!radio_rstn) begin
        ticks <= 0;
        prev <= 0;
        qualified <= 0;
        alternating <= 0;
        discontinuity <= 0;
    end else begin
        if (sample) ticks <= ticks + 64'd1;
        prev <= sample;
        discontinuity <= qualified && bad;
        if (bad) begin
            qualified <= 0;
            alternating <= 0;
        end else if (!qualified) begin
            alternating <= alternating + 1'b1;
            qualified <= &alternating;
        end
    end
end

reg request,ack;
reg [63:0] held_ticks;
(* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] req_sync,ack_sync,valid_sync;
always @(posedge adc_clk or negedge radio_rstn) begin
    if (!radio_rstn) begin
        req_sync <= 0;
        ack <= 0;
        held_ticks <= 0;
    end else begin
        req_sync <= {req_sync[0],request};
        if (req_sync[1]!=ack) begin
            held_ticks <= ticks;
            ack <= req_sync[1];
        end
    end
end
reg [63:0] snapshot;
reg [5:0] age;
reg seen,live;
wire stalled = &age;
wire arrived = request == ack_sync[1];
always @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        request <= 1;
        ack_sync <= 0;
        valid_sync <= 0;
        snapshot <= 0;
        age <= 0;
        seen <= 0;
        live <= 0;
    end else begin
        ack_sync <= {ack_sync[0],ack};
        valid_sync <= {valid_sync[0],qualified};
        if (arrived) begin
            request <= !request;
            snapshot <= held_ticks;
            age <= 0;
        end else if (!stalled) age <= age + 1'b1;
        if (stalled || !valid_sync[1]) begin
            seen <= 0;
            live <= 0;
        end else if (arrived) begin
            seen <= 1;
            live <= seen;
        end
    end
end
reg aw_pending,w_pending,bvalid,conflict;
assign S_AXI_AWREADY = rstn && !aw_pending && !bvalid;
assign S_AXI_WREADY = rstn && !w_pending && !bvalid;
assign S_AXI_BRESP = 2'b10;
assign S_AXI_BVALID = bvalid;
wire got_aw = S_AXI_AWREADY && S_AXI_AWVALID;
wire got_w = S_AXI_WREADY && S_AXI_WVALID;
always @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        aw_pending <= 0;
        w_pending <= 0;
        conflict <= 0;
        bvalid <= 0;
    end else begin
        if (got_aw || got_w) conflict <= 1;
        if ((aw_pending || got_aw) && (w_pending || got_w)) begin
            aw_pending <= 0;
            w_pending <= 0;
            bvalid <= 1;
        end else begin
            if (got_aw) aw_pending <= 1;
            if (got_w) w_pending <= 1;
            if (S_AXI_BREADY) bvalid <= 0;
        end
    end
end
wire safe = live && valid_sync[1] && !stalled && !conflict;
assign iq_transport_idle = safe;
reg [31:0] upper,rdata;
reg rvalid,rerror,paired;
assign S_AXI_ARREADY = rstn && !rvalid;
assign S_AXI_RVALID = rvalid;
assign S_AXI_RDATA = rdata;
assign S_AXI_RRESP = {rerror,1'b0};
always @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        upper <= 0;
        paired <= 0;
        rvalid <= 0;
        rerror <= 0;
        rdata <= 0;
    end else begin
        if (!safe) paired <= 0;
        if (S_AXI_ARREADY && S_AXI_ARVALID) begin
            rvalid <= 1;
            rerror <= 0;
            rdata <= 0;
            case (S_AXI_ARADDR)
                7'h00: rdata <= 32'h4f424301;
                7'h04: rdata <= {28'd0,conflict,stalled,valid_sync[1],safe};
                7'h08: if (safe) begin
                    rdata <= snapshot[31:0];
                    upper <= snapshot[63:32];
                    paired <= 1;
                end else rerror <= 1;
                7'h0c: begin
                    if (paired && safe) rdata <= upper;
                    else rerror <= 1;
                    paired <= 0;
                end
                default: rerror <= 1;
            endcase
        end else if (S_AXI_RREADY) rvalid <= 0;
    end
end
endmodule
`default_nettype wire
