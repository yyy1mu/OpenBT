`timescale 1ns / 1ps
// One outstanding AXI-Lite write and read, independently.
module obc_ctrl_regs #(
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
    output reg  [1:0]  s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
    output reg         s_axi_bvalid,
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
    output reg  [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
    output reg  [1:0]  s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
    output reg         s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
    input  wire        s_axi_rready,
    output wire        rgb_data,
    output wire        fan_pwm,
    input wire [1:0] lock_pins, input wire tx_sense,input wire diag_permit, output wire [3:0] diag_ctrl,
    input wire radio_clk,tx_flush,
    output wire tx_offer,
    output wire [31:0] tx_epoch,tx_id,
    output wire [13:0] tx_fields,
    output wire [215:0] tx_payload,
    input wire tx_taken,tx_discard,
    input wire rx_push,
    input wire [383:0] rx_record,
    output wire rx_ready,
    input wire event_valid,
    input wire [1:0] event_index,
    input wire [31:0] event_word,
    output wire event_pop,event_wrst,event_rrst,boot_reset,
    input wire cfg_accept,
    output wire cfg_load,cfg_role,output wire [1:0] cfg_seqn,
    output wire [31:0] cfg_epoch,
    output wire [127:0] cfg_key,
    output wire [63:0] cfg_iv,input wire [31:0] boot_status,input wire [31:0] first_fault,input wire [5:0] probe_status,output reg halt,
    input wire crypto_live,crypto_idle,input wire [31:0] crypto_epoch,
    output wire crypto_hold,crypto_retire,output wire [31:0] retire_epoch,
    input wire retire_ack,input wire [1:0] retire_seqn,
    output wire mode_write,output wire [2:0] mode_value,
    input wire mode_writable,mode_completed,mode_failed
);
    localparam [31:0] DEFAULT_PERIOD = CLK_FREQ_HZ / 25000;
    reg [23:0] rgb;
    reg [31:0] fan_period, fan_high;
    reg [11:0] write_addr;
    reg [31:0] write_data;
    reg [3:0]  write_strb;
    reg addr_pending, data_pending;
    integer lane;
    wire queue_ready,clearing,radio_clearing;
    (* ASYNC_REG="TRUE" *) reg [2:0] event_radio_reset,event_cpu_reset;
    always @(posedge radio_clk or negedge s_axi_aresetn)
        if(!s_axi_aresetn) event_radio_reset<=3'b111;
        else event_radio_reset<={event_radio_reset[1:0],1'b0};
    always @(posedge s_axi_aclk or negedge s_axi_aresetn)
        if(!s_axi_aresetn) event_cpu_reset<=3'b111;
        else event_cpu_reset<={event_cpu_reset[1:0],1'b0};
    assign event_wrst=event_radio_reset[2];
    assign event_rrst=event_cpu_reset[2];
    reg boot_request,boot_word;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [2:0] boot_release;
    always @(posedge radio_clk or posedge event_wrst)
        if(event_wrst) boot_release<=0;
        else boot_release<={boot_release[1:0],boot_request};
    assign boot_reset=!boot_release[2];
    reg [21:0] boot_hold;
    reg boot_done;
    always @(posedge radio_clk or posedge event_wrst)
        if(event_wrst) boot_done<=0;
        else if(!boot_reset && boot_status[23]) boot_done<=1;
    always @(posedge radio_clk)
        if(!boot_reset && !boot_done && boot_status[23]) boot_hold<={boot_status[22:16],boot_status[14:0]};
    (* ASYNC_REG="TRUE" *) reg [2:0] boot_sync;
    (* ASYNC_REG="TRUE" *) reg [21:0] boot_meta,boot_data;
    always @(posedge s_axi_aclk) begin
        boot_meta<=boot_hold;
        boot_data<=boot_meta;
    end
    reg [31:0] boot_snapshot;
    always @(posedge s_axi_aclk or posedge event_rrst)
        if(event_rrst) begin boot_sync<=0;boot_snapshot<=0;end
        else begin
            boot_sync<={boot_sync[1:0],boot_done};
            if(boot_sync[2] && !boot_snapshot[23]) boot_snapshot<={8'hc6,1'b1,boot_data[21:15],1'b0,boot_data[14:0]};
        end
    reg queue_flush=1;
    always @(posedge radio_clk or posedge event_wrst)
        if(event_wrst) queue_flush<=1;
        else queue_flush<=tx_flush;
    wire [3:0] word_index;
    reg interrupted;
    reg [5:0] header_high;
    wire [3:0] packet_type={header_high[2:0],write_data[31]};
    wire [1:0] llid=write_data[30:29];
    wire [4:0] length=write_data[28:24];
    wire legal=llid!=0 && ((packet_type==3 && length<=17) ||
                            (packet_type==4 && llid!=3 && length<=27));
    wire value_ok=(word_index!=0 || write_data!=0) &&
                  (word_index!=2 || (write_data[31:6]==0 && write_data[5:3]!=0)) &&
                  (word_index!=3 || legal);
    wire execute=addr_pending && data_pending && !s_axi_bvalid && s_axi_aresetn;
    wire intact=!interrupted && !clearing && write_strb==4'hf;
    (* ASYNC_REG="TRUE", SHREG_EXTRACT="NO" *) reg [1:0] sense_meta,lock_sync;
    reg [1:0] sense_guard;
    wire [2:0] sense_sync={sense_guard[1] | tx_sense,lock_sync};
    reg [2:0] pin_slot=3'd7;
    reg [15:0] trace_id;
    wire measuring,recorded;
    wire [2:0] reason,origin,dest;
    wire [1:0] initial_locks,at_guard,final_locks;
    wire [15:0] elapsed,rx_first,tx_first,rx_last,tx_last;
    reg [2:0] mode_requested;
    reg [1:0] mode_result;
    reg [2:0] control_value;
    reg mode_word,trace_word,fan_full,halt_word;
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn || execute) begin
            fan_full<=0;halt_word<=0;mode_word<=0;trace_word<=0;control_value<=0;
        end else if(s_axi_wready && s_axi_wvalid) begin
            fan_full<=s_axi_wdata==32'd4000;
            halt_word<=s_axi_wdata==1;
            mode_word<=s_axi_wdata<=32'd4;
            trace_word<=s_axi_wdata[31:3]=={16'h4c4b,13'd0} && s_axi_wdata[2:0]<6;
            control_value<=s_axi_wdata[2:0];
        end
    end
    wire mode_available=mode_writable;
    assign mode_write=execute && write_strb==15 && mode_available && write_addr==12'h174 && mode_word && (control_value!=4 || intact);
    assign mode_value=control_value[2:0];
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            mode_requested<=0;
            mode_result<=0;
        end else if (mode_write) begin
            mode_requested<=mode_value;
            mode_result<=0;
        end else if (mode_failed || mode_completed) mode_result<={mode_failed,mode_completed};
    end
    wire diag_access=execute && write_addr==12'h140 && write_strb==15;
    reg diag_stale,park_word;
    wire diag_pending=addr_pending || data_pending || (s_axi_awready && s_axi_awvalid) || (s_axi_wready && s_axi_wvalid);
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn || execute) begin diag_stale<=0;park_word<=0;end
        else begin
            if(!diag_permit && diag_pending) diag_stale<=1;
            if(s_axi_wready && s_axi_wvalid) park_word<=s_axi_wdata==0;
        end
    end
    wire park=diag_access && park_word;
    wire launch=diag_permit && !diag_stale && diag_access && trace_word && !measuring && !sense_sync[2];
    wire abort_trace=!diag_permit || park;
    assign diag_ctrl={pin_slot,1'b0};
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn) begin
            sense_meta<=0;lock_sync<=0;sense_guard<=2'b11;pin_slot<=7;trace_id<=0;
        end else begin
            sense_meta<=lock_pins;lock_sync<=sense_meta;sense_guard<={sense_guard[0],1'b0};
            if(abort_trace || sense_sync[2]) pin_slot<=7;
            else if(launch) begin pin_slot<=control_value;trace_id<=trace_id+1'b1;end
        end
    end
    obc_lock_trace #(.LIMIT(62500),.GUARD(2002)) trace(
        .clk(s_axi_aclk),.rst_n(s_axi_aresetn),.start(launch),.cancel(abort_trace),
        .tx_active(sense_sync[2]),.target(control_value),.slot(pin_slot),.lock_sample(sense_sync[1:0]),
        .busy(measuring),.done(recorded),.status(reason),.origin(origin),.dest(dest),
        .initial_locks(initial_locks),.at_guard(at_guard),.final_locks(final_locks),
        .elapsed(elapsed),.rx_first(rx_first),.tx_first(tx_first),.rx_last(rx_last),.tx_last(tx_last));
    wire [7:0] command_status;
    wire command_ready;
    wire command_start=execute && intact && write_addr[11:4]==8'h16 && write_addr[1:0]==0 && write_data!=0 && command_ready;
    obc_crypto_command command(.cpu(s_axi_aclk),.radio(radio_clk),.cpu_clear(clearing),.radio_clear(radio_clearing),
        .start(command_start),.op(write_addr[3:2]),.target(write_data),.status(command_status),.ready(command_ready),
        .live(crypto_live),.quiet(crypto_idle),.epoch(crypto_epoch),.hold(crypto_hold),.retire(crypto_retire),
        .retire_epoch(retire_epoch),.retired(retire_ack),.seqn(retire_seqn));
    wire cfg_window=write_addr[11:5]==7'h09 && write_addr[1:0]==0;
    always @(posedge s_axi_aclk)
        if(!s_axi_aresetn)halt<=0;
        else if(execute && write_addr==12'h02c && halt_word && write_strb==15)halt<=1;
    wire cfg_write=execute && cfg_window && write_strb==4'hf;
    wire cfg_ready,cfg_reject,cfg_handed;
    wire [2:0] cfg_next;
    wire [31:0] cfg_submitted;
    reg [31:0] cfg_delivered;
    reg cfg_error;
    wire cfg_clear=execute && intact && write_addr==12'h10c && write_data==1;
    wire cfg_put=cfg_write && intact && !cfg_error;
    obc_config cfg(.cpu(s_axi_aclk),.radio(radio_clk),.reset(!s_axi_aresetn),.cpu_clear(clearing),.radio_clear(radio_clearing),.abort_partial(cfg_clear),
        .put(cfg_put),.addr(write_addr[4:2]),.data(write_data),.ready(cfg_ready),.reject(cfg_reject),
        .accept(cfg_accept && !tx_flush),.load(cfg_load),.epoch(cfg_epoch),.role(cfg_role),.seqn(cfg_seqn),.key(cfg_key),.iv(cfg_iv),
        .next_word(cfg_next),.submitted(cfg_submitted),.handed(cfg_handed));
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn) begin
            cfg_error<=0;cfg_delivered<=0;
        end else begin
            if(clearing || cfg_clear) cfg_error<=0;
            else if(execute && cfg_window && (!intact || cfg_reject)) cfg_error<=1;
            if(clearing) cfg_delivered<=0;
            else if(cfg_handed) cfg_delivered<=cfg_submitted;
        end
    end
    reg started,canceled;
    wire blocked=clearing || canceled;
    wire queue_word=write_addr>=12'h040 && write_addr<=12'h064 && write_addr[1:0]==0;
    wire canceled_write=(blocked || interrupted) && write_strb==4'hf &&
                         (queue_word || (write_addr==12'h024 && write_data==1));
    wire push=execute && intact && !canceled && queue_ready && value_ok && write_addr=={6'd1,word_index,2'd0};
    wire abort_partial=execute && intact && write_addr==12'h024 && write_data==1;
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn || execute) interrupted<=0;
        else if(clearing && (addr_pending || data_pending || (s_axi_awready && s_axi_awvalid) ||
                (s_axi_wready && s_axi_wvalid))) interrupted<=1;
        if(!s_axi_aresetn || clearing || abort_partial) header_high<=0;
        else if(push && word_index==2) header_high<=write_data[5:0];
    end
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn) begin started<=0;canceled<=0;end
        else begin
            if(!clearing) started<=1;
            if((started && clearing) || (execute && interrupted && canceled_write)) canceled<=1;
            else if(abort_partial) canceled<=0;
        end
    end
    reg [30:0] accepted_count;
    reg receipt_valid;
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn) begin
            accepted_count<=0;
            receipt_valid<=0;
        end else if(clearing || abort_partial) receipt_valid<=0;
        else if(push) begin
            receipt_valid<=word_index==9;
            if(word_index==9) accepted_count<=accepted_count+1'b1;
        end
    end
    obc_tx_fifo queue(.wc(s_axi_aclk),.rc(radio_clk),.flush(queue_flush),
        .put(push),.data(write_data),.abort_word(abort_partial),.ready(queue_ready),
        .offer(tx_offer),.epoch(tx_epoch),.id(tx_id),.fields(tx_fields),.payload(tx_payload),
        .taken(tx_taken),.discard(tx_discard),.word_index(word_index),.clearing(clearing),
        .read_reset(radio_clearing));

    wire event_window=s_axi_araddr[11:4]==8'h0d && s_axi_araddr[1:0]==0;
    wire event_match=event_window && event_valid && s_axi_araddr[3:2]==event_index;
    reg event_pending;
    reg [31:0] event_finished;
    assign event_pop=s_axi_aresetn && event_pending && s_axi_rvalid && s_axi_rready && event_valid;
    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn) begin
            event_pending<=0;
            event_finished<=0;
        end else begin
            if(s_axi_arready && s_axi_arvalid) event_pending<=event_match;
            else if(s_axi_rvalid && s_axi_rready) event_pending<=0;
            if(event_pop && event_index==3) event_finished<=event_finished+1'b1;
        end
    end
    wire rx_valid;
    wire [3:0] rx_index;
    wire [31:0] rx_word;
    reg [30:0] rx_generation;
    reg [31:0] rx_finished;
    reg rx_armed,rx_pending,was_clearing;
    wire rx_access=rx_armed && !clearing;
    wire rx_window=s_axi_araddr>=12'h090 && s_axi_araddr<=12'h0bc && s_axi_araddr[1:0]==0;
    wire rx_match=rx_access && rx_valid && rx_window && s_axi_araddr==12'h090+{6'd0,rx_index,2'b0};
    wire rx_pop=rx_pending && s_axi_rvalid && s_axi_rready && rx_access && rx_valid;
    obc_rx_fifo rx_queue(.wc(radio_clk),.rc(s_axi_aclk),.wrst(radio_clearing),.rrst(clearing),
        .push(rx_push),.record(rx_record),.ready(rx_ready),.valid(rx_valid),
        .index(rx_index),.word(rx_word),.pop(rx_pop));

    always @(posedge s_axi_aclk) begin
        if(!s_axi_aresetn) begin
            rx_generation<=0;
            rx_finished<=0;
            was_clearing<=1;
            rx_armed<=0;
            rx_pending<=0;
        end else begin
            was_clearing<=clearing;
            if(clearing) begin
                if(!was_clearing) rx_generation<=rx_generation+1'b1;
                rx_armed<=0;
                rx_pending<=0;
            end else if(s_axi_arready && s_axi_arvalid) begin
                if(s_axi_araddr==12'h084) rx_armed<=1;
                rx_pending<=rx_match;
            end else if(s_axi_rvalid && s_axi_rready) rx_pending<=0;
            if(rx_pop && rx_index==11) rx_finished<=rx_finished+1'b1;
        end
    end

    // AW and W are captured separately: either channel may arrive first.
    assign s_axi_awready = s_axi_aresetn && !addr_pending && !s_axi_bvalid;
    assign s_axi_wready  = s_axi_aresetn && !data_pending && !s_axi_bvalid;
    assign s_axi_arready = s_axi_aresetn && !s_axi_rvalid;

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            boot_request <= 0;
            boot_word <= 0;
            rgb <= 24'd0;
            fan_period <= DEFAULT_PERIOD;
            fan_high <= 32'd0;
            write_addr <= 12'd0;
            write_data <= 32'd0;
            write_strb <= 4'd0;
            addr_pending <= 1'b0;
            data_pending <= 1'b0;
            s_axi_bvalid <= 1'b0;
            s_axi_bresp <= 2'b00;
        end else begin
            if (s_axi_awready && s_axi_awvalid) begin
                write_addr <= s_axi_awaddr;
                addr_pending <= 1'b1;
            end
            if (s_axi_wready && s_axi_wvalid) begin
                boot_word <= s_axi_wdata==32'h42535431;
                write_data <= clearing || interrupted ? 0 : s_axi_wdata;
                write_strb <= s_axi_wstrb;
                data_pending <= 1'b1;
            end
            if (clearing && data_pending) write_data <= 0;
            if (s_axi_bvalid && s_axi_bready)
                s_axi_bvalid <= 1'b0;
            if (addr_pending && data_pending && !s_axi_bvalid) begin
                boot_word <= 0;
                write_data <= 0;
                addr_pending <= 1'b0;
                data_pending <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp <= 2'b00;
                if((interrupted || clearing) && write_addr<=12'h008) begin
                    if(write_strb!=15 || !fan_full) s_axi_bresp<=2'b10;
                    else case(write_addr)
                        12'h004: fan_period<=32'd4000;
                        12'h008: fan_high<=32'd4000;
                        default: s_axi_bresp<=2'b10;
                    endcase
                end
                else case (write_addr)
                    12'h010: if(write_strb==15 && boot_word && !boot_request && !event_rrst)
                        boot_request<=1;
                    else s_axi_bresp<=2'b10;
                    12'h174: if(!mode_write) s_axi_bresp<=2'b10;
                    12'h160,12'h164,12'h168,12'h16c: if(!command_start)s_axi_bresp<=2'b10;
                    12'h140: if(!launch && !park) s_axi_bresp<=2'b10;
                    12'h02c: if(!halt_word || write_strb!=15)s_axi_bresp<=2'b10;
                    12'h000: for (lane = 0; lane < 3; lane = lane + 1)
                        if (write_strb[lane])
                            rgb[lane*8 +: 8] <= write_data[lane*8 +: 8];
                    12'h004: for (lane = 0; lane < 4; lane = lane + 1)
                        if (write_strb[lane])
                            fan_period[lane*8 +: 8] <= write_data[lane*8 +: 8];
                    12'h008: for (lane = 0; lane < 4; lane = lane + 1)
                        if (write_strb[lane])
                            fan_high[lane*8 +: 8] <= write_data[lane*8 +: 8];
                    default: if(!cfg_write && !cfg_clear && !push && !abort_partial && !canceled_write) s_axi_bresp <= 2'b10;
                endcase
            end
        end
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_rvalid <= 1'b0;
            s_axi_rdata <= 32'd0;
            s_axi_rresp <= 2'b00;
        end else begin
            if (s_axi_rvalid && s_axi_rready)
                s_axi_rvalid <= 1'b0;
            if (s_axi_arready && s_axi_arvalid) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp <= 2'b00;
                case (s_axi_araddr)
                    12'h140: s_axi_rdata <= {trace_id,initial_locks,at_guard,final_locks,dest,origin,2'd0,recorded,measuring};
                    12'h144: s_axi_rdata <= {13'd0,reason,elapsed};
                    12'h148: s_axi_rdata <= {rx_last,rx_first};
                    12'h14c: s_axi_rdata <= {tx_last,tx_first};
                    12'h17c: s_axi_rdata <= first_fault;
                    12'h178: s_axi_rdata <= {25'd0,mode_requested,1'b0,mode_result,mode_available};
                    12'h170: s_axi_rdata <= {24'd0,command_status};
                    12'h150: s_axi_rdata <= {16'd62500,16'd2002};
                    12'h154: s_axi_rdata <= {26'd0,sense_sync,pin_slot};
                    12'h000: s_axi_rdata <= {8'd0, rgb};
                    12'h004: s_axi_rdata <= fan_period;
                    12'h008: s_axi_rdata <= fan_high;
                    12'h00c: s_axi_rdata <= CLK_FREQ_HZ;
                    12'h02c: s_axi_rdata <= {26'd0,probe_status};
                    12'h010: s_axi_rdata <= boot_snapshot;
                    12'h028: s_axi_rdata <= {receipt_valid && !clearing,accepted_count};
                    12'h020: s_axi_rdata <= blocked ? 32'h20 : {27'd0,word_index,queue_ready};
                    12'h080: s_axi_rdata <= rx_access ? {27'd0,rx_index,rx_valid} : 32'h20;
                    12'h084,12'h110: s_axi_rdata <= {clearing,rx_generation};
                    12'h088: s_axi_rdata <= rx_finished;
                    12'h0c0: s_axi_rdata <= {29'd0,event_index,event_valid};
                    12'h100: s_axi_rdata <= {26'd0,clearing,cfg_error,cfg_next,cfg_ready && !cfg_error && !clearing};
                    12'h104: s_axi_rdata <= cfg_submitted;
                    12'h108: s_axi_rdata <= clearing ? 0 : cfg_delivered;
                    12'h0c4: s_axi_rdata <= event_finished;
                    default: begin
                        s_axi_rdata <= rx_match ? rx_word : event_match ? event_word : 32'd0;
                        if(!rx_window && !event_window) s_axi_rresp <= 2'b10;
                    end
                endcase
            end
        end
    end

    board_ctrl_ws2812 #(.CLK_FREQ_HZ(CLK_FREQ_HZ)) led (
        .clk(s_axi_aclk), .resetn(s_axi_aresetn), .rgb(rgb), .data_out(rgb_data)
    );
    board_ctrl_pwm #(.DEFAULT_PERIOD(DEFAULT_PERIOD)) fan (
        .clk(s_axi_aclk), .resetn(s_axi_aresetn),
        .period_request(fan_period), .high_request(fan_high), .pwm_out(fan_pwm)
    );
endmodule
