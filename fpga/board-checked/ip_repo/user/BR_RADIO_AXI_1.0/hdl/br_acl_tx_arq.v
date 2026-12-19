`timescale 1ns/1ps
`default_nettype none
module br_acl_tx_arq #(parameter integer SEALED_DM1_TX=0,STOP_VERDICT=0,KEEP_ON_SKIP=0) (
    input wire clk,rst_n,live,permit,
    input wire submit,submit_dh1,
    input wire stop_commit,stop_tid,
    input wire [255:0] submit_data,
    input wire [4:0] submit_meta,
    input wire [2:0] live_lt,
    output wire tx_sealed,sealed_abort,tx_stop,
    output wire ready,rejected,occupied,
    input wire rx_open,
    input wire [27:0] open_tag,
    input wire peer_valid,peer_arqn,peer_flow,
    input wire [27:0] peer_tag,
    input wire opportunity,
    input wire [27:0] request_tag,
    input wire [63:0] request_tick,
    input wire drained,
    input wire [63:0] drained_tick,
    output wire selected,retry,acked,tx_seqn,tx_dh1,
    output wire [255:0] tx_data,
    output wire attempt_drained, next_payload_seqn, input wire skip_slot
);
    reg full,attempted,sending,waiting,last_sent,next_seqn;
    reg [255:0] payload;
    reg payload_dh1,payload_sealed,failed,payload_stop,held_tid;
    wire internal_stop=STOP_VERDICT==1 && SEALED_DM1_TX==1 && payload_stop;
    wire load_stop=STOP_VERDICT==1 && SEALED_DM1_TX==1 && stop_commit;
    reg [2:0] payload_lt;
    reg [63:0] start_tick;
    reg [27:0] slot_tag;
    reg have_tag,header_seen,allowed;
    wire skip=KEEP_ON_SKIP && skip_slot && !sending;
    wire enabled=rst_n && live && permit;
    wire [27:0] advance=open_tag-slot_tag;
    wire new_slot=rx_open && open_tag[1:0]==0 && (!have_tag || (!advance[27] && |advance));
    wire header=enabled && !rx_open && have_tag && !header_seen && peer_valid && peer_tag==slot_tag;
    assign sealed_abort=SEALED_DM1_TX==1 && rst_n && full && (payload_sealed || internal_stop) && (!live || (!permit && !skip) || payload_lt!=live_lt);
    wire complete=!sealed_abort && enabled && !rx_open && sending && drained && drained_tick==start_tick;
    assign next_payload_seqn=next_seqn;
    assign attempt_drained=complete;
    assign occupied=rst_n && live && full;
    assign ready=(enabled || (rst_n && live && skip)) && !full && !failed;
    wire [1:0] llid=submit_data[1:0];
    wire [4:0] length=submit_data[7:3];
    // Metadata is captured with the ciphertext, not inferred from unused bytes.
    wire sealed_ok=SEALED_DM1_TX==1 && live_lt!=0 && submit_meta[2:0]==live_lt && submit_meta[3]==next_seqn;
    wire format_ok=submit_dh1 ? (llid==1 || llid==2) && length<=27 : llid!=0 && length<=17;
    wire legal=(!submit_meta[4] || sealed_ok) && format_ok;
    assign rejected=ready && submit && !legal;
    assign acked=!sealed_abort && header && full && waiting && peer_arqn;
    assign selected=!sealed_abort && enabled && !rx_open && opportunity && allowed && request_tag==slot_tag && full && !sending && !waiting;
    assign tx_sealed=SEALED_DM1_TX==1 && selected && payload_sealed;
    assign tx_stop=selected && internal_stop && !held_tid;
    assign retry=selected && attempted;
    assign tx_seqn=rst_n && live && (selected ? next_seqn : last_sent);
    assign tx_dh1=occupied && payload_dh1;
    // Only the fixed ACL-C LMP_ACCEPTED(STOP_ENCRYPTION_REQ) can use this path.
    wire [255:0] stop_frame={232'd0,8'h12,7'd3,held_tid,8'h17};
    assign tx_data=occupied ? (internal_stop ? stop_frame : payload) : 256'd0;

    always @(posedge clk) begin
        if(!enabled) begin
            have_tag<=0; header_seen<=0; allowed<=0;
        end else if(new_slot) begin
            slot_tag<=open_tag; have_tag<=1; header_seen<=0; allowed<=0;
        end else if(header) begin
            header_seen<=1; allowed<=peer_flow;
        end else if(opportunity && request_tag==slot_tag) allowed<=0;
    end
    always @(posedge clk) begin
        if(!rst_n || !live) begin
            full<=0; attempted<=0; sending<=0; waiting<=0;
            last_sent<=0; next_seqn<=1; failed<=0;
        end else if(sealed_abort) begin
            full<=0; attempted<=0; sending<=0; waiting<=0; failed<=1;
        end else begin
            if(ready && load_stop) begin
                payload_stop<=1;held_tid<=stop_tid;
                payload_dh1<=0;payload_sealed<=0;payload_lt<=live_lt;
                full<=1;attempted<=0;
            end else if(ready && submit && !rejected) begin
                payload_stop<=0;
                payload<=submit_data;
                payload_dh1<=submit_dh1;
                payload_sealed<=submit_meta[4]; payload_lt<=submit_meta[2:0];
                full<=1; attempted<=0;
            end else if(acked) begin
                full<=0; attempted<=0; next_seqn<=!next_seqn;
            end
            if(!permit || new_slot) sending<=0;
            else if(selected) begin
                start_tick<=request_tick;
                sending<=1; attempted<=1;
            end else if(complete) sending<=0;
            if(!permit || header) waiting<=0;
            else if(complete) begin
                waiting<=1; last_sent<=next_seqn;
            end
        end
    end
endmodule
`default_nettype wire
