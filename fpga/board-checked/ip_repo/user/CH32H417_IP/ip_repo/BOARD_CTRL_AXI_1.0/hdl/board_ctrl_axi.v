`timescale 1ns / 1ps
// One outstanding AXI-Lite write and read, independently.
module board_ctrl_axi #(
    parameter integer CLK_FREQ_HZ = 100000000
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 S_AXI_CLK CLK", X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI, ASSOCIATED_RESET s_axi_aresetn" *)
    input  wire        s_axi_aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 S_AXI_RST RST", X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        s_axi_aresetn,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR", X_INTERFACE_PARAMETER = "PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 12, READ_WRITE_MODE READ_WRITE, HAS_BURST 0, HAS_LOCK 0, HAS_CACHE 0, HAS_QOS 0, HAS_REGION 0, SUPPORTS_NARROW_BURST 0, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 1" *)
    input  wire [11:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWPROT" *)
    input  wire [2:0]  s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *)
    input  wire        s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *)
    output wire        s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)
    input  wire [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)
    input  wire [3:0]  s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)
    input  wire        s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)
    output wire        s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)
    output wire  [1:0]  s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
    output wire         s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)
    input  wire        s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)
    input  wire [11:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARPROT" *)
    input  wire [2:0]  s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *)
    input  wire        s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *)
    output wire        s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)
    output wire  [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
    output wire  [1:0]  s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
    output wire         s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
    input  wire        s_axi_rready,
    output wire        rgb_data,
    output wire        fan_pwm,
    input wire [1:0] lock_pins, input wire tx_sense,input wire diag_permit, output wire [3:0] diag_ctrl,
    output wire mode_write,output wire [2:0] mode_value,
    input wire mode_writable,mode_completed,mode_failed,
    input wire [15:0] air_diag,
    input wire radio_clk,air_stop,air_enable,air_idle,
    input wire [2:0] air_lt,input wire [27:0] air_slot,input wire [1:0] air_seq,
    input wire air_rx_offer,air_resume_offer,air_rx_seq,air_accept,input wire [31:0] air_rx_ticket,
    input wire [256:0] air_rx_data,
    output wire [1:0] air_stop_auth,
    output wire air_rx_take,air_verdict,air_pass,output wire [31:0] air_ticket,air_epoch,
    input wire air_tx_ready,air_attempt,air_ack,
    output wire air_tx_valid,air_tx_dh,air_live,air_fault,
    output wire [31:0] air_resume_ticket,output wire [4:0] air_meta,output wire [255:0] air_tx_data
);
 wire clk=radio_clk;
 wire boot_reset;
 wire live,cleared,halt,commit,crypto_idle,crypto_hold,retire_req;
 wire [1:0] seeds;
 reg [1:0] snapshot;
 reg accepted_retire,failed;
 wire [31:0] retire_epoch,current_epoch;
 wire [31:0] descriptor,qid,event_word,generation;
 wire [13:0] qfields;
 wire [215:0] qpayload;
 wire [383:0] rx_record,ccm_record;
 wire rotate;
 reg start_seq;
 wire [1:0] event_index;
 wire [127:0] key;
 wire [63:0] iv;
 wire tx_offer,taken,discarded,rx_commit,rx_ready,event_valid,event_pop,ewrst,errst,load_ready,load,role;

 wire [31:0] boot_status;
 (* ASYNC_REG="TRUE" *) reg [1:0] halt_sync;
 (* ASYNC_REG="TRUE" *) reg [3:0] meta_status,cpu_status;
 (* KEEP="TRUE" *) reg [3:0] radio_status;
 always @(posedge clk) begin
   if(ewrst) radio_status<=4'b1000;
   else radio_status<={halt_sync[1] || failed || air_stop,failed,cleared,live};
 end
 wire stop=halt_sync[1] || failed || air_stop;
 wire blocked=stop;
 always @(posedge clk)begin
   if(ewrst)begin halt_sync<=0;failed<=0;accepted_retire<=0;snapshot<=0;end
   else begin
     halt_sync<={halt_sync[0],halt};
     if(air_fault)failed<=1;
     accepted_retire<=retire_req && crypto_idle && retire_epoch==current_epoch && !stop;
     if(retire_req && crypto_idle)snapshot<=air_seq;
   end
 end
 always @(posedge s_axi_aclk)begin
   if(errst)begin meta_status<=0;cpu_status<=0;end
   else begin meta_status<=radio_status;cpu_status<=meta_status;end
 end
 wire [31:0] fault_view;
 obc_ctrl_regs #(.CLK_FREQ_HZ(CLK_FREQ_HZ)) ctrl_axi(
    .mode_write(mode_write),.mode_value(mode_value),.mode_writable(mode_writable),
    .mode_completed(mode_completed),.mode_failed(mode_failed),
    .s_axi_aclk(s_axi_aclk),
    .s_axi_aresetn(s_axi_aresetn),
    .s_axi_awaddr(s_axi_awaddr),
    .s_axi_awprot(s_axi_awprot),
    .s_axi_awvalid(s_axi_awvalid),
    .s_axi_awready(s_axi_awready),
    .s_axi_wdata(s_axi_wdata),
    .s_axi_wstrb(s_axi_wstrb),
    .s_axi_wvalid(s_axi_wvalid),
    .s_axi_wready(s_axi_wready),
    .s_axi_bresp(s_axi_bresp),
    .s_axi_bvalid(s_axi_bvalid),
    .s_axi_bready(s_axi_bready),
    .s_axi_araddr(s_axi_araddr),
    .s_axi_arprot(s_axi_arprot),
    .s_axi_arvalid(s_axi_arvalid),
    .s_axi_arready(s_axi_arready),
    .s_axi_rdata(s_axi_rdata),
    .s_axi_rresp(s_axi_rresp),
    .s_axi_rvalid(s_axi_rvalid),
    .s_axi_rready(s_axi_rready),
    .rgb_data(rgb_data),
    .fan_pwm(fan_pwm),
    .lock_pins(lock_pins),.tx_sense(tx_sense),.diag_permit(diag_permit),.diag_ctrl(diag_ctrl),
    .crypto_live(live),.crypto_idle(crypto_idle),.crypto_epoch(current_epoch),.crypto_hold(crypto_hold),
    .crypto_retire(retire_req),.retire_epoch(retire_epoch),.retire_ack(accepted_retire),.retire_seqn(snapshot),
    .first_fault(fault_view),.probe_status({cpu_status,2'b00}),.halt(halt),.boot_status(boot_status),.radio_clk(clk),.tx_flush(stop || blocked),.cfg_accept(load_ready && !blocked && !stop && air_idle),.cfg_load(load),
    .cfg_seqn(seeds),.cfg_key(key),.cfg_iv(iv),.cfg_epoch(generation),.cfg_role(role),
 .tx_offer(tx_offer),.tx_epoch(descriptor),.tx_id(qid),.tx_fields(qfields),.tx_payload(qpayload),
 .tx_taken(taken),.tx_discard(discarded),.rx_push(rx_commit || rotate),.rx_record(rx_record),.rx_ready(rx_ready),
 .event_valid(event_valid),.event_index(event_index),.event_word(event_word),.event_pop(event_pop),
 .boot_reset(boot_reset),.event_wrst(ewrst),.event_rrst(errst));
 wire [35:0] tx_count,rx_count,saved_count,tx_ticket;
 wire [31:0] saved_epoch,match_epoch,match_id,mic,tag;
 wire [215:0] result,cipher;
 wire [13:0] fields;
 wire done,tx_done,ok,request,tx_intent,tx_present,rx_request,tx_fault,rx_fault,event_fault,admit,submit;
 reg outstanding,inflight,submitted,attempted;
 reg [35:0] held_count;
 reg [31:0] held_epoch;
 wire enabled=live && air_enable && !stop && !accepted_retire;
 assign air_live=live;
 assign air_epoch=current_epoch;
 wire start_take,start_decision,start_received,ccm_take,ccm_verdict,saved_seq;
 wire [1:0] stop_auth;
 wire result_valid=done || tx_done;
 wire [31:0] rid=result_valid ? match_id : 32'd0;
 wire [31:0] rep=result_valid ? match_epoch : 32'd0;
 assign air_ticket=start_decision ? air_rx_ticket : rid;
 assign air_verdict=start_decision || ccm_verdict;
 assign air_stop_auth=start_decision ? 2'b01 : stop_auth;
 assign air_rx_take=start_take || ccm_take;
 assign crypto_idle=enabled && crypto_hold && air_idle && !outstanding && !inflight && !air_rx_offer;
 reg ack_pending,ack_valid;
 always @(posedge clk)begin
   if(ewrst || !enabled)begin ack_pending<=0;ack_valid<=0;end
   else begin
     ack_pending<=air_ack;
     ack_valid<=air_ack && submitted && attempted && !air_attempt;
   end
 end
 wire pause_fault,pause_held,authenticated_pass;
 wire [13:0] saved_fields;
 reg [63:0] pending_iv,iv0,iv1,iv2,iv3;
 reg [2:0] rotations;
 reg check_iv,fresh_iv,iv_fault;
 wire rotate_ready,rotate_window,start_vote;
 assign rotate=start_decision && air_accept;
 always @(posedge clk)begin
   if(ewrst || !enabled || rotate)start_seq<=0;
   else if(start_take)start_seq<=air_rx_seq;
 end
 assign rx_record=rotate ? {current_epoch,air_rx_ticket,4'd0,air_slot,rx_count[31:0],rx_count[35:32],
                            20'd0,1'b1,start_seq,air_lt,11'd0,216'd0} : ccm_record;
 wire capture_iv=rx_commit && saved_fields[10:0]=={4'd3,2'd3,5'd17} && result[215:208]==8'd132;
 integer octet;
 always @(posedge clk)begin
   if(ewrst || stop || accepted_retire || current_epoch==0)begin
     pending_iv<=0;iv0<=(load && load_ready && !ewrst && !stop && !accepted_retire) ? iv : 0;
     iv1<=0;iv2<=0;iv3<=0;rotations<=0;check_iv<=0;fresh_iv<=0;iv_fault<=0;
   end else if(capture_iv)begin
     for(octet=0;octet<8;octet=octet+1)pending_iv[octet*8+:8]<=result[207-octet*8-:8];
     check_iv<=1;fresh_iv<=0;
   end else if(check_iv)begin
     check_iv<=0;
     if(rotations>=4 || pending_iv==iv0 || (rotations>=1 && pending_iv==iv1) ||
        (rotations>=2 && pending_iv==iv2) || (rotations>=3 && pending_iv==iv3))iv_fault<=1;
     else fresh_iv<=1;
   end else if(rotate)begin
     iv3<=iv2;iv2<=iv1;iv1<=iv0;iv0<=pending_iv;pending_iv<=0;
     rotations<=rotations+1'b1;fresh_iv<=0;
   end
 end
 // While held before START, inspect and the CCM RX offer are both disabled.
 wire can_start=pause_held && !start_received && rx_ready && fresh_iv && !iv_fault && rotate_window && !outstanding && !inflight && !ack_pending;
 assign start_decision=start_vote && can_start;
 obc_stop_gate pause_gate(.request(tx_intent),.clk(clk),.reset(ewrst),.live(enabled),.epoch(current_epoch),
  .taken(taken),.commit(commit),.tx_fields(qfields),.tx_head(qpayload[215:200]),
  .pass(authenticated_pass),.accepted(air_accept && rx_commit),.rx_fields(saved_fields),.rx_op(result[215:208]),
  .resumed(start_received),.auth(stop_auth),.stopped(pause_held),.fault(pause_fault));
 obc_start_gate start_gate(.clk(clk),.reset(ewrst),.live(enabled && !crypto_hold),.held(pause_held),
  .stop_commit(stop_auth[1] && air_accept && rx_commit),.stop_seq(saved_seq),.offer(air_rx_offer),
  .resume_offer(air_resume_offer && can_start),.seqn(air_rx_seq),.accepted(air_accept && start_decision),.epoch(current_epoch),
  .ticket(air_rx_ticket),.slot(air_slot),.lt(air_lt),.packet(air_rx_data),.take(start_take),
  .decision(start_vote),.received(start_received));
 assign air_pass=authenticated_pass && !pause_fault;
 (* KEEP="TRUE" *) reg [31:0] fault_hold;
 (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [31:0] fault_meta,fault_sync;
 reg [1:0] fault_settle;
 reg missed,prior_live;
 wire ack_error=enabled && ack_pending && !commit;
 always @(posedge clk)begin
   prior_live<=!ewrst && live;
   if(ewrst || load)begin fault_hold<=0;missed<=0;end
   else if((live || prior_live) && !fault_hold[31])begin
     if(air_diag[3])missed<=1;
     if(stop || air_fault || |air_diag[15:7] || air_diag[0])
       fault_hold<={1'b1,iv_fault,pause_fault,rx_fault,tx_fault,event_fault,ack_error,halt_sync[1],
                    submitted,attempted,ack_pending,air_attempt,air_ack,missed,air_enable,outstanding,air_diag};
   end
 end
 always @(posedge s_axi_aclk)begin
   if(errst)begin fault_meta<=0;fault_sync<=0;fault_settle<=0;end
   else begin
     fault_meta<=fault_hold;fault_sync<=fault_meta;
     fault_settle<={fault_settle[0],fault_sync[31]};
   end
 end
 assign fault_view=(&fault_settle && fault_sync[31]) ? fault_sync : 32'd0;
 assign air_fault=iv_fault || pause_fault || rx_fault || tx_fault || event_fault || (enabled && ack_pending && !commit);
 always @(posedge clk)begin
   if(ewrst || !live || submit || commit)attempted<=0;
   else if(air_attempt && submitted)attempted<=1;
   if(ewrst || !live)begin outstanding<=0;inflight<=0;submitted<=0;held_count<=0;held_epoch<=0;end
   else begin
     if(ccm_take)inflight<=1;else if(done)inflight<=0;
     if(taken)outstanding<=1;else if(commit)outstanding<=0;
     if(submit)begin submitted<=1;held_count<=tx_ticket;held_epoch<=rep;end
     else if(commit)submitted<=0;
   end
 end
 obc_event events(.clk(clk),.cpu(s_axi_aclk),.wrst(ewrst),.rrst(errst),.cancel(!live || stop),
  .taken(taken),.attempt(air_attempt && submitted),.commit(commit),.epoch(current_epoch),.id(qid),.count(tx_count),
  .admit(admit),.fault(event_fault),.valid(event_valid),.index(event_index),.word(event_word),.pop(event_pop));
 wire resume_job=start_received && pause_held && qfields=={air_lt,4'd3,2'd3,5'd2} && qpayload[215:200]==16'h0611 && tx_count==0;
 wire inspect=enabled && (!pause_held || resume_job) && !crypto_hold && tx_offer && !outstanding;
 assign discarded=inspect && (descriptor!=current_epoch || qfields[13:11]!=air_lt);
 wire [255:0] frame;
 obc_tx_job tx(clk,live,air_tx_ready && enabled,inspect && !discarded && admit,taken,tx_done,ok,air_seq[1],rx_ready,air_lt,qfields,current_epoch,qid,match_epoch,match_id,tag,tx_count,result,request,submit,air_tx_dh,tx_fault,air_meta,tx_ticket,frame,tx_intent,tx_present);
 reg [31:0] resume_ticket;
 always @(posedge clk)begin
   if(ewrst || !enabled || !pause_held || commit)resume_ticket<=0;
   else if(rotate)resume_ticket<=air_rx_ticket;
 end
 assign air_resume_ticket=enabled && start_received && pause_held && !submitted ? resume_ticket : 0;
 assign air_tx_valid=enabled && tx_present;
 assign air_tx_data=submit ? frame : 256'd0;
 obc_air_rx rx(.clk(clk),.reset(ewrst),.live(enabled),.room(rx_ready),.lt(air_lt),.epoch(current_epoch),.count(rx_count),.slot(air_slot),
  .offer(air_rx_offer && !crypto_hold && !pause_held && !air_resume_offer),.candidate(air_rx_data),.seqn(air_rx_seq),.ticket(air_rx_ticket),.request(rx_request),.fields(fields),.cipher(cipher),.mic(mic),
  .take(ccm_take),.done(done),.ok(ok),.rid(match_id),.rep(match_epoch),.result(result),.verdict(ccm_verdict),.saved_seq(saved_seq),.pass(authenticated_pass),.saved_fields(saved_fields),.accepted(air_accept && !start_decision),.commit(rx_commit),
  .saved_count(saved_count),.saved_epoch(saved_epoch),.record(ccm_record),.fault(rx_fault));
 obc_session #(.QUALIFIED_LOAD(1),.EARLY_MATCH(1)) ses(.rotate(rotate),.next_iv(pending_iv),.rotate_ready(rotate_ready),.rotate_window(rotate_window),.clk(clk),.reset(boot_reset),.stop(stop || accepted_retire),.load(load),.key(key),.iv(iv),.epoch_in(generation),.peripheral(role),
  .cleared(cleared),.boot_status(boot_status),.live(live),.load_ready(load_ready),.epoch(current_epoch),
  .tx_valid(request),.rx_valid(rx_request),.tx_epoch(descriptor),.rx_epoch(current_epoch),.tx_id(qid),.rx_id(air_rx_ticket),
  .tx_ack(ack_valid && enabled && submitted),.rx_accept(air_accept && air_pass),.ack_epoch(held_epoch),.accept_epoch(saved_epoch),.ack_count(held_count),.accept_count(saved_count),
  .tx_commit(commit),.rx_commit(rx_commit),.tx_count(tx_count),.rx_count(rx_count),.tx_fields(qfields),.rx_fields(fields),.tx_data(qpayload),.rx_data(cipher),.rx_mic(mic),
  .tx_take(taken),.rx_take(ccm_take),.tx_done(tx_done),.rx_done(done),.ok(ok),.result_id(match_id),.result_epoch(match_epoch),.tag(tag),.result(result));
endmodule
