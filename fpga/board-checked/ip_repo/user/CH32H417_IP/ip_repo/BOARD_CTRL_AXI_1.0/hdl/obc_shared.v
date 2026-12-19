`timescale 1ns/1ps
`default_nettype none
module obc_shared #(parameter integer EARLY_MATCH=0)(
 input wire clk,wipe,load,
 input wire [127:0] key,
 input wire [63:0] iv,
 input wire [31:0] epoch_in,
 input wire peripheral,
 output wire load_ready,live,
 input wire tx_valid,rx_valid,
 input wire [31:0] tx_epoch,rx_epoch,tx_id,rx_id,
 input wire [35:0] tx_count,rx_count,
 input wire [13:0] tx_fields,rx_fields,
 input wire [215:0] tx_data,rx_data,
 input wire [31:0] rx_mic,
 output wire tx_take,rx_take,tx_done,rx_done,ok,
 output wire [31:0] result_id,result_epoch,tag,
 output wire [215:0] result,
 input wire reset, output wire [31:0] boot_status,
 input wire rotate,input wire [63:0] next_iv,output wire idle
);
 reg [31:0] epoch,owner_id;
 reg [63:0] session_iv;
 reg role,busy,owner_rx;
 wire ready,keyed,done,valid;
 wire [215:0] data;
 wire [31:0] auth;
 wire normal=!reset && boot_status[23] && boot_status[22];
 wire clear_session=wipe || !normal;
 assign load_ready=!clear_session && ready && epoch==0;
 wire install=load && load_ready && epoch_in!=0;
 reg key_pending;
 reg [127:0] key_stage;
 always @(posedge clk) begin
    key_pending<=install;
    key_stage<=install ? key : 128'd0;
 end
 assign live=!clear_session && !key_pending && keyed && epoch!=0;
 wire grant=live && ready && !busy;
 assign rx_take=grant && rx_valid && rx_epoch==epoch && !(&rx_count);
 assign tx_take=grant && !rx_take && tx_valid && tx_epoch==epoch && !(&tx_count);
 reg launch;
 assign idle=grant && !launch && !wipe;
 reg [13:0] fields;
 reg [35:0] launch_count;
 reg [215:0] launch_body;
 reg [31:0] launch_mic;
 always @(posedge clk) begin
    if(clear_session || !(rx_take || tx_take)) begin
        launch<=0;fields<=0;launch_count<=0;launch_body<=0;launch_mic<=0;
    end else begin
        launch<=1;
        fields<=rx_take ? rx_fields : tx_fields;
        launch_count<=rx_take ? rx_count : tx_count;
        launch_body<=rx_take ? rx_data : tx_data;
        launch_mic<=rx_take ? rx_mic : 0;
    end
 end
 wire bw,bl,bs,bd,dir;
 wire [127:0] bk;
 wire [63:0] biv;
 wire [35:0] bc;
 wire [13:0] bf,selected_fields;
 wire [215:0] body;
 wire [31:0] mic;
 obc_boot boot(clk,reset,boot_status,ready,keyed,done,valid,data,auth,
    bw,bl,bs,bd,bk,biv,bc,dir,bf,body,mic);
 assign selected_fields=normal ? fields : bf;
 obc_ccm core(clk,normal ? wipe : bw,normal ? (key_pending && !wipe) : bl,normal ? key_stage : bk,
    normal ? (launch && !wipe) : bs,normal ? owner_rx : bd,normal ? session_iv : biv,
    normal ? launch_count : bc,normal ? (role^owner_rx) : dir,
    selected_fields[13:11],selected_fields[10:7],selected_fields[6:5],selected_fields[4:0],
    normal ? launch_body : body,normal ? launch_mic : mic,
    ready,keyed,done,valid,data,auth);
 wire complete=live && busy && done;
 assign rx_done=complete && owner_rx;
 assign tx_done=complete && !owner_rx;
 // EARLY_MATCH is private to the board comparators. Only *_done authorizes use.
 assign result_id=(EARLY_MATCH || complete) ? owner_id : 0;
 assign result_epoch=(EARLY_MATCH || complete) ? epoch : 0;
 assign ok=complete && valid;
 assign result=ok ? data : 216'd0;
 assign tag=ok && tx_done ? auth : 32'd0;
 always @(posedge clk) begin
    if(clear_session) begin
        epoch<=0;session_iv<=0;role<=0;
    end else if(install) begin
        epoch<=epoch_in;session_iv<=iv;role<=peripheral;
    end else if(rotate)session_iv<=next_iv;
    if(clear_session || complete) begin
        busy<=0;owner_id<=0;owner_rx<=0;
    end else if(rx_take || tx_take) begin
        busy<=1;owner_rx<=rx_take;owner_id<=rx_take ? rx_id : tx_id;
    end
 end
endmodule
`default_nettype wire
