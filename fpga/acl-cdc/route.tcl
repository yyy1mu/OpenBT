set acl_dir [file dirname [file normalize [info script]]]
set root [file normalize $acl_dir/../board-checked]
if {$argc!=1} {error "expected V2 report directory"}
set out [file normalize [lindex $argv 0]]
file mkdir $out
open_project $root/OmniCore-SDR-Firmware.xpr
open_bd_design [get_files system.bd]
source $root/scripts/br_connection_bd.tcl
source $root/scripts/diag14_board_bd.tcl
br_r1t1_check_wrappers $root
foreach cell {BR_RADIO_AXI_0 br_connection_0} {
    foreach flag {SEALED_DM1_TX SEALED_DM1_RX STOP_VERDICT RESUME_RX RESUME_TX} {
        if {[get_property CONFIG.$flag [get_bd_cells $cell]] ne "1"} {error "Disabled $cell $flag"}
    }
}
puts "RESUME_ROUTE_CONFIG_PASS cells=2 flags=5"
if {[get_property PART [current_project]] ne "xc7z020clg400-2"} {error "Unexpected part"}
if {[get_property TOP [get_filesets sources_1]] ne "system_wrapper"} {error "Unexpected top"}
set files [get_files -compile_order sources -used_in synthesis -of_objects [get_filesets sources_1]]
set fd [open $acl_dir/../actual.txt r]
set expected [split [string trim [read $fd]] "\n"]
close $fd
if {[llength $files]!=189 || [llength $expected]!=189} {error "Unexpected sources [llength $files]"}
set current {}
foreach f $files {
    if {[string first "$root/" $f] != 0} {error "external input $f"}
    lappend current [string range $f [expr {[string length $root]+1}] end]
}
if {[lsort $current] ne [lsort $expected]} {error "synthesis inputs changed"}
if {[get_property CONFIG.DAC_DDS_DISABLE [get_bd_cells axi_ad9361]] != 1} {error "legacy DAC active"}
puts "SEALED_ROUTE_PREFLIGHT_PASS inputs=189 top=system_wrapper"
set run [get_runs impl_1]
set_property STEPS.PLACE_DESIGN.ARGS.DIRECTIVE ExtraNetDelay_high $run
set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore $run
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore $run
set hook $acl_dir/impl.tcl
set existing [get_property STEPS.OPT_DESIGN.TCL.PRE $run]
if {$existing ni [list "" $hook]} {error "Unexpected pre-optimization hook: $existing"}
set_property STEPS.OPT_DESIGN.TCL.PRE $hook $run
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true $run
if {[get_property STEPS.OPT_DESIGN.TCL.PRE $run] ne $hook || ![file isfile $hook]} {error "No CDC pre-optimization hook"}
puts "SEALED_ROUTE_HOOK $hook"
set synth [get_runs synth_1]
puts "OBC_ROUTE_PARENT [get_property STATUS $synth] refresh=[get_property NEEDS_REFRESH $synth]"
if {[get_property STATUS $synth] ne "synth_design Complete!" || [get_property NEEDS_REFRESH $synth]} {error "parent not current"}
foreach {step name} {PLACE_DESIGN.TCL.PRE impl_overconstrain.tcl ROUTE_DESIGN.TCL.POST impl_clear_overconstrain.tcl} {
    if {[file normalize [get_property STEPS.$step $run]] ne "$root/scripts/$name"} {error "missing hook $step"}
}
set x [get_files -quiet -of_objects [get_filesets constrs_1] *v2_skew.xdc]
if {[llength $x]!=1 || ![get_property USED_IN_IMPLEMENTATION $x] || [get_property USED_IN_SYNTHESIS $x] || [get_property PROCESSING_ORDER $x] ne "LATE" || [get_property CONSTRSET $run] ne "constrs_1"} {error "V2 skew setup"}
launch_runs impl_1 -to_step {phys_opt_design (Post-Route)} -jobs 6
wait_on_run impl_1
set stage [get_property STATUS $run]
set route [file join [get_property DIRECTORY $run] system_wrapper_postroute_physopt.dcp]
if {![file isfile $route] || ![file isfile [file join [file dirname $route] .post_route_phys_opt_design.end.rst]]} {
    error "Board 1R1T route failed with status '$stage': missing final checkpoint or completion marker"
}
close_project
open_checkpoint $route
source $acl_dir/scope.tcl
report_timing_summary -delay_type min_max -max_paths 20 -report_unconstrained -file $out/timing_summary.rpt
report_route_status -file $out/route_status.rpt
report_clocks -file $out/clocks.rpt
report_utilization -file $out/utilization.rpt
report_clock_interaction -delay_type min_max -file $out/clock_interaction.rpt
set radio [get_clocks -quiet rx_clk]
if {[llength $radio]!=1 || abs([get_property PERIOD $radio]-16.000000)>0.001} {error "Incorrect physical 1R1T LVDS DATA_CLK: $radio"}
if {[llength [get_cells -quiet -hier -filter {REF_NAME == BUFR && NAME =~ *br_div2*}]]} {error {Unexpected BR fast-to-slow divider in 1R1T netlist}}
foreach delay {max min} {
    report_timing -from $radio -to $radio -delay_type $delay -max_paths 30 -file $out/radio_${delay}.rpt
}
report_bus_skew -file $out/bus_skew.rpt
report_utilization -hierarchical -hierarchical_depth 10 -file $out/hierarchy.rpt
report_cdc -details -file $out/cdc.rpt
report_methodology -file $out/methodology.rpt
report_drc -file $out/drc.rpt
if {[llength [get_drc_violations -quiet -filter {NAME =~ REQP-1840* || NAME =~ CHECK-3*}]]} {error "unsafe RAM or truncated DRC"}
puts QUEUE_RAM_ROUTE_DRC_PASS
report_design_analysis -congestion -file $out/congestion.rpt
check_diag_banks post_route
foreach {clk period} {rx_clk 16 ad9361_fb_clk 16 clk_fpga_0 10 clk_fpga_1 5} {
    set c [get_clocks -quiet $clk]
    if {[llength $c]!=1 || abs([get_property PERIOD $c]-$period)>0.0001} {error "clock mismatch $clk"}
}
if {[llength [get_clocks -quiet *]] != 4 || [llength [get_clocks -quiet br_div2.clk_divided]] || [llength [get_clocks -quiet clk_fb_40m]] || [llength [get_nets -quiet CLK_FB_FPGA_IBUF]]} {error "unexpected clock tree"}
foreach name {CLK_FB_FPGA gps_pps_0 AD9361_SYNC} {
    if {[llength [get_ports -quiet $name]]} {error "removed port returned $name"}
}
puts OBC_ROUTE_CLOCKS_PASS
set boxes [get_cells -quiet -hier -filter {NAME =~ *BOARD_CTRL_AXI_0* && REF_NAME =~ RAMB18*}]
source $acl_dir/loads.tcl
source $acl_dir/probe.tcl
qcheck verify
source $acl_dir/session.tcl
session15::run verify
foreach q {ctrl_axi/queue ctrl_axi/rx_queue ctrl_axi/cfg events/fifo} {
set qr [get_cells -quiet -hier -filter "NAME =~ */BOARD_CTRL_AXI_0/*/$q/* && REF_NAME =~ RAMB18*"]
if {[llength $qr]!=1 || [llength $boxes]!=6} {error "unexpected RAMs $boxes"}
set clocks [get_clocks -of_objects [get_pins [list $qr/CLKARDCLK $qr/CLKBWRCLK]]]
if {[lsort $clocks] ne {clk_fpga_0 rx_clk}} {error "queue clocks $clocks"}
}
set boxes [get_cells -quiet -hier -filter {NAME =~ */BOARD_CTRL_AXI_0/*/ses/engine/* && REF_NAME =~ RAMB18*}]
if {[llength $boxes]!=2} {error "missing BIST BRAMs"}
foreach box $boxes {
    if {![string match */ses/engine/core/aes/box/* $box]} {error "unexpected RAM $box"}
    foreach pin {CLKARDCLK CLKBWRCLK} {
        set clock [get_clocks -of_objects [get_pins $box/$pin]]
        if {$clock ne "rx_clk"} {error "unexpected BIST clock $clock"}
    }
}
puts AIR15_BIST_ROUTE_PASS
source $root/scripts/br_hop_cdc_constraints.tcl
source $root/scripts/br_phase_cdc_constraints.tcl
br_hop_cdc::validate_design board verify $out/br_hop_cdc_paths.tsv 16.000000
br_phase_cdc::audit verify $out/br_phase_cdc_paths.tsv board 16.000000
source $acl_dir/br_acl_cdc_constraints.tcl
br_acl_cdc::audit board verify $out/br_acl_cdc_paths.tsv
source $acl_dir/br_acl_tx_cdc_constraints.tcl
br_acl_tx_cdc::audit board verify $out/br_acl_tx_cdc_paths.tsv
source $acl_dir/br_sealed_cdc_constraints.tcl
source $acl_dir/hub.tcl
source $acl_dir/verify_hub.tcl
check_shared_reset_routed verify $out/br_hub_cdc_paths.tsv
source $acl_dir/locks.tcl
check_shared_locks route
source $acl_dir/drive.tcl
check_slot_drivers
source $acl_dir/permit.tcl
check_permit route
puts SLOT_DRIVE_verify_PASS
source $acl_dir/postroute_sealed.tcl
br_postroute_sealed::audit verify $out/br_postroute_sealed_paths.tsv

source $acl_dir/br_scan_cdc_constraints.tcl
br_scan_cdc::audit board verify $out/br_scan_cdc_paths.tsv
source $acl_dir/postguard.tcl
check_v2_board
check_tx_v2
source $acl_dir/buses.tcl
puts "BR_R1T1_V2_ROUTE_REPORTED checkpoint=$route"
