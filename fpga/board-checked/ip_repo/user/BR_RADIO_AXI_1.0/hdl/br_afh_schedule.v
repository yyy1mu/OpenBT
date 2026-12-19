`timescale 1ns/1ps
`default_nettype none
// Radio-clock domain. One submit pulse per validated link-manager command.
module br_afh_schedule #(parameter integer LOCAL_VALIDATOR=0, PAIR_LOOKAHEAD=0) (
    input wire clk,live,afh_submit,afh_mode,
    input wire [31:0] afh_instant,
    input wire [79:0] afh_map,
    input wire [27:0] native_clock,upcoming,
    input wire pair_advance,pair_replace,
    input wire [25:0] pair_replacement,
    output reg afh_accepted,afh_rejected,
    output wire afh_active,selected_mode,
    output wire current_bank,upcoming_bank,upcoming_mode,
    output wire [79:0] upcoming_map
);
    reg checking,pending,pending_mode,active_mode,active_bank;
    reg [27:0] instant;
    reg [79:0] pending_map,active_map;
    reg [6:0] index,count;
    wire [6:0] used_total=count+pending_map[index];
    wire [27:0] input_tick={afh_instant[26:0],1'b0};
    wire [27:0] elapsed=native_clock-instant;
    wire elapsed_ok;
    generate if(PAIR_LOOKAHEAD) begin : stage_due
        wire [25:0] edge_instant=(!checking && !pending) ? input_tick[27:2] : instant[27:2];
        br_afh_due_preview counter(.clk(clk),.pair_clock(native_clock[27:2]),.instant_pair(edge_instant),
            .advance_pair(pair_advance),.replace_pair(pair_replace),.replacement_pair(pair_replacement),.due(elapsed_ok));
    end else begin : direct_due
        assign elapsed_ok=!elapsed[27];
    end endgenerate
    wire due=pending && elapsed_ok;
    wire preview=due || (pending && upcoming==instant);
    assign current_bank=active_bank ^ due;
    assign upcoming_bank=active_bank ^ preview;
    assign selected_mode=due ? pending_mode : active_mode;
    assign afh_active=live && selected_mode;
    assign upcoming_mode=live && (preview ? pending_mode : active_mode);
    assign upcoming_map=preview ? pending_map : active_map;
    // While idle these fields are unobservable. Freeze them from admission
    // through validation and the clock instant at which the map takes effect.
    always @(posedge clk) if(!checking && !pending) begin
        pending_mode<=afh_mode;
        pending_map<=afh_map;
        instant<=input_tick;
    end
    wire reject_command=checking || pending || |afh_instant[31:27] || afh_instant[0] ||
                        (afh_mode && afh_map[79]);
    generate if(LOCAL_VALIDATOR) begin : autonomous_count
        always @(posedge clk) begin
            if(!checking || index==78) begin count<=0; index<=0; end
            else begin count<=used_total; index<=index+1'b1; end
        end
    end else begin : command_count
        always @(posedge clk) if(live) begin
            if(afh_submit && !reject_command && afh_mode) begin count<=0; index<=0; end
            else if(checking && index!=78) begin count<=used_total; index<=index+1'b1; end
        end
    end endgenerate
    always @(posedge clk) begin
        afh_accepted<=0; afh_rejected<=0;
        if(!live) begin
            pending<=0; checking<=0; active_mode<=0; active_map<=0; active_bank<=0;
        end else begin
            if(due) begin
                active_bank<=!active_bank;
                active_mode<=pending_mode; active_map<=pending_map; pending<=0;
            end
            if(checking) begin
                if(index==78) begin
                    checking<=0;
                    if(used_total<20) afh_rejected<=1;
                    else begin pending<=1; afh_accepted<=1; end
                end
            end
            if(afh_submit) begin
                if(reject_command) afh_rejected<=1;
                else begin
                    if(afh_mode) checking<=1;
                    else begin pending<=1; afh_accepted<=1; end
                end
            end
        end
    end
endmodule
module br_afh_due_preview (
    input wire clk,advance_pair,replace_pair,
    input wire [25:0] pair_clock,instant_pair,replacement_pair,
    output reg due
);
    wire [25:0] pair_age=pair_clock-instant_pair;
    wire [25:0] replacement_age=replacement_pair-instant_pair;
    wire carry_into_sign=advance_pair && (&pair_age[24:0]);
    always @(posedge clk)
        due<=replace_pair ? !replacement_age[25] : !(pair_age[25]^carry_into_sign);
endmodule
`default_nettype wire
