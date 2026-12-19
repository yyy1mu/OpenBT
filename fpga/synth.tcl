set root [file normalize [pwd]]
open_project $root/OmniCore-SDR-Firmware.xpr
open_bd_design [get_files system.bd]
generate_target all [get_files system.bd]
update_compile_order -fileset sources_1
source $root/scripts/br_connection_bd.tcl
source $root/scripts/diag14_board_bd.tcl
br_r1t1_check_wrappers $root
foreach flag {DIRECT_TIME_FAULT USE_TIME_DISCONTINUITY} {
    if {[get_property CONFIG.$flag [get_bd_cells br_connection_0]] ne "1"} {error "Disabled $flag"}
}
puts "USB31_DIRECT_FAULT_SYNTH_CONFIG_PASS"
foreach cell {BR_RADIO_AXI_0 br_connection_0} {
    foreach flag {SEALED_DM1_TX SEALED_DM1_RX STOP_VERDICT RESUME_RX RESUME_TX} {
        if {[get_property CONFIG.$flag [get_bd_cells $cell]] ne "1"} {error "Disabled $cell $flag"}
    }
}
puts "RESUME_SYNTH_CONFIG_PASS cells=2 flags=5"
if {[get_property CONFIG.DAC_DDS_DISABLE [get_bd_cells axi_ad9361]] != 1} {error "DDS active"}
set run [get_runs synth_1]
if {[get_property PART [current_project]] ne "xc7z020clg400-2"} {error "Unexpected part"}
if {[get_property TOP [get_filesets sources_1]] ne "system_wrapper"} {error "Unexpected top"}
set files [get_files -compile_order sources -used_in synthesis -of_objects [get_filesets sources_1]]
set fd [open ../actual.txt r]
set expected [split [string trim [read $fd]] "\n"]
close $fd
if {[llength $files]!=[llength $expected]} {error "compile closure changed"}
foreach f $files {if {[lsearch -exact $expected [string range $f [expr {[string length $root]+1}] end]]<0} {error "unexpected input $f"}}
puts "OBC_SYNTH_PREFLIGHT_PASS [llength $files]"
if {$argv eq "preflight"} {
    close_project
    exit 0
}
if {$argc != 0} {error "Expected no arguments or preflight"}
reset_run synth_1
launch_runs synth_1 -jobs 6
wait_on_run synth_1
set stage [get_property STATUS $run]
set dcp [file join [get_property DIRECTORY $run] system_wrapper.dcp]
if {![file isfile $dcp] || ![file isfile [file join [file dirname $dcp] .vivado.end.rst]]} {error "Synthesis failed: $stage"}
puts "SEALED_SYNTH_DCP_READY $stage $dcp"
open_run synth_1
foreach pattern {*axi_ad9361_adc_dma* *axi_ad9361_dac_dma* *util_ad9361_adc_pack* *util_ad9361_dac_upack* *util_ad9361_divclk* *OC_HOP_ENGINE_AXI*} {
    if {[llength [get_cells -quiet -hier -filter "NAME =~ $pattern"]]} {error "residual block $pattern"}
}
report_utilization -hierarchical -hierarchical_depth 10 -file ../synth-hier.rpt
report_utilization -file ../synth-util.rpt
set fd [open ../hierarchy.tsv w]
foreach cell [get_cells -hier -filter {IS_PRIMITIVE == 0}] {
    puts $fd "[get_property NAME $cell]\t[get_property REF_NAME $cell]"
}
close $fd
report_drc -checks [get_drc_checks {LUTLP-1 MDRV-1}] -file ../logic-drc.rpt
set loops [get_drc_violations -quiet -filter {NAME =~ LUTLP-1* || NAME =~ MDRV-1*}]
puts "AIR_LOGIC_DRC $loops"
report_cdc -details -file ../synth-cdc.rpt
report_clocks -file ../synth-clocks.rpt
foreach pattern {*ad_dds* *axi_ad9361_tdd* *ad_tdd_control* *up_tdd_cntrl* *ad_pps_receiver* *util_tdd_sync* *CH32H417_Fsm* *ch417_std* *oc_timekeeper* *oc_afifo* *br_uhsif* *br_pclk_watch* *br_probe_ctrl*} {
    if {[llength [get_cells -quiet -hier -filter "REF_NAME =~ $pattern"]]} {error "residual block $pattern"}
}
foreach {pattern expected} {oc_hold_xfer* 6 br_task_guard 1 br_connection_channel 1 br_r1t1_sample_align 1 br_acl_tx_arq 1 br_sealed_rx_gate 1} {
    set actual [llength [get_cells -quiet -hier -filter "REF_NAME =~ $pattern && IS_PRIMITIVE == 0"]]
    if {$expected != $actual} {error "expected $expected of $pattern, found $actual"}
}
foreach {pattern expected} {held_ticks_reg* 64 snapshot_reg* 64 radio_release_reg* 3} {
    set actual [llength [get_cells -quiet -hier -filter "NAME =~ */CH32H417_IP_0/*/$pattern && IS_SEQUENTIAL"]]
    if {$expected != $actual} {error "expected $expected of $pattern, found $actual"}
}
foreach pattern {axi_ad9361_tx_channel* up_dac_channel*} {
 set count [llength [get_cells -quiet -hier -filter "REF_NAME =~ $pattern && IS_PRIMITIVE == 0"]]
 if {$count != 4} {error "expected 4 of $pattern got $count"}
}
foreach item {OC_SYNC_AXI oc_sync_core oc_sync_axi ocs_hold_xfer} {
 if {[llength [get_cells -quiet -hier -filter "REF_NAME =~ *$item*"]]} {error "residual $item"}
}
foreach name {CLK_FB_FPGA gps_pps_0 AD9361_SYNC} {
 if {[llength [get_ports -quiet $name]]} {error "obsolete port $name"}
}
if {[llength [get_clocks -quiet clk_fb_40m]]} {error "40 MHz monitor remains"}
foreach {name pin} {REF_OUT T9 TRIG Y6} {
 set p [get_ports -quiet [format {%s[0]} $name]]
 if {[llength $p]!=1 || [get_property PACKAGE_PIN $p] ne $pin} {error "incorrect location $name"}
 set buf [get_cells -of_objects [get_pins -leaf -of_objects [get_nets -of_objects $p]]]
 set driver [get_cells -of_objects [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $buf/I]] -filter {DIRECTION == OUT}]]
 if {[get_property REF_NAME $buf] ne "OBUF" || [get_property REF_NAME $driver] ne "GND"} {error "unexpected drive $name $buf $driver"}
 puts "OBC_SOLO_GROUND $p $pin $driver"
}
set first [all_fanout -flat -endpoints_only -from [get_ports UART_RX]]
if {[llength $first]!=1 || ![regexp {obc_uart_sync_0/.*/rx_sync_reg\[0\]/D$} [get_property NAME $first]]} {error "UART first $first"}
set a [get_cells -of_objects $first]
set second [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins -of_objects $a -filter {REF_PIN_NAME == Q}]] -filter {DIRECTION == IN}]
if {[llength $second]!=1 || ![regexp {rx_sync_reg\[1\]/D$} [get_property NAME $second]]} {error "UART loads $second"}
set b [get_cells -of_objects $second]
foreach reg [list $a $b] {
 if {![get_property ASYNC_REG $reg] || [get_property INIT $reg] ne "1'b1" || [get_property REF_NAME $reg] ne "FDRE" || [get_property NAME [get_clocks -of_objects [get_pins -of_objects $reg -filter {REF_PIN_NAME == C}]]] ne "clk_fpga_0"} {error "UART register $reg"}
}
set link [get_timing_paths -from $a -to $b -max_paths 1]
if {[llength $link]!=1 || [get_property REQUIREMENT $link]!=10 || [get_property SLACK $link]<=0} {error "UART timing"}
set sinks [all_fanout -flat -endpoints_only -from [get_pins -of_objects $b -filter {REF_PIN_NAME == Q}]]
if {![regexp {axi_uart16550_0/.*/sin_d1_reg/D} $sinks]} {error "UART sink $sinks"}
puts "OBC_UART_CHAIN_PASS $first $second [get_property SLACK $link] $sinks"
set boxes [get_cells -quiet -hier -filter {NAME =~ *BOARD_CTRL_AXI_0* && REF_NAME =~ RAMB18*}]
if {[llength $boxes]!=6} {error "expected 2 shared S-box and 4 queue RAMB18: $boxes"}
foreach q {queue rx_queue cfg events/fifo} {
 set mem [get_cells -quiet -hier -filter "NAME =~ *BOARD_CTRL_AXI_0*/$q/* && REF_NAME =~ RAMB18*"]
 if {[llength $mem]!=1} {error "missing dedicated RAMB18 for $q: $boxes"}
}
set bist [get_cells -quiet -hier -filter {NAME =~ *BOARD_CTRL_AXI_0* && REF_NAME =~ *obc_boot*}]
if {![llength $bist]} {error "no BIST instance"}
foreach ref {obc_crypto_command obc_lock_trace obc_aes128 obc_ccm obc_session obc_air_rx obc_tx_job obc_stop_gate obc_start_gate} {
 set instances [get_cells -quiet -hier -filter "NAME =~ *BOARD_CTRL_AXI_0* && REF_NAME == $ref"]
 if {[llength $instances]!=1} {error "expected one $ref, got $instances"}
}
foreach ref {obc_link_probe obc_probe_acl_tx_arq obc_probe_sealed_rx_gate MMCME2_ADV} {
 if {[llength [get_cells -quiet -hier -filter "NAME =~ *BOARD_CTRL_AXI_0* && REF_NAME == $ref"]]} {error "legacy probe $ref"}
}
puts "AIR14_BIST_SYNTH_PASS $boxes $bist"
set rule [get_drc_checks -quiet REQP-1840]
if {[llength $rule]!=1 || ![get_property IS_ENABLED $rule]} {error "missing RAMB18 check"}
report_drc -checks $rule -file ../queue-drc.rpt
set hits [get_drc_violations -quiet -filter {NAME =~ REQP-1840*}]
if {[llength $hits]} {error "async BRAM controls $hits"}
puts QUEUE_RAM_DRC_PASS
foreach dir {RX TX} {
 set portsinks [all_fanout -flat -endpoints_only -from [get_ports AD9361_${dir}_LOCK]]
 set n 0
 foreach pin $portsinks {
  set cell [get_cells -of_objects $pin]
  if {![get_property ASYNC_REG $cell]} {error "unsynchronized $pin"}
  if {[get_clocks -of_objects [get_pins $cell/C]] eq "rx_clk"} {
   incr n
   if {[string first "digital_radio.front/[string tolower $dir]_lock_sync_reg" $pin]<0} {error "unexpected first $pin"}
   set loads [get_pins -of_objects [get_nets -segments -of_objects [get_pins $cell/Q]] -filter {IS_LEAF && DIRECTION==IN}]
   if {[llength $loads]!=1 || ![get_property ASYNC_REG [get_cells -of_objects $loads]]} {error "first stage fanout $loads"}
  }
 }
 if {$n!=1 || [llength $portsinks]!=3} {error "lock chain $dir $portsinks"}
 puts "SHARED_LOCK_SYNTH_PASS $dir $portsinks"
}
foreach pattern {obc_mode_cdc obc_tx_monitor obc_tx_guard br_connection_channel} {
 set cells [get_cells -hier -quiet -filter "REF_NAME =~ $pattern* && IS_PRIMITIVE == 0"]
 puts "V2_HIER $pattern $cells"
 if {![llength $cells]} {error "lost $pattern"}
}
if {[llength $loops]} {error "logic violations $loops"}
set receipts [get_cells -quiet -hier -filter {NAME =~ */br_connection_0/inst/start_ack_complete_reg* && IS_SEQUENTIAL}]
if {![llength $receipts]} {error "missing USB31 ACK completion register"}
set sources [get_pins -of_objects $receipts -filter {REF_PIN_NAME == Q}]
set to_cfg [filter [all_fanout -flat -endpoints_only -from $sources] {NAME =~ */BOARD_CTRL_AXI_0/inst/ctrl_axi/cfg/*}]
set fd [open ../ack-sinks.txt w]
foreach sink [lsort $to_cfg] {puts $fd $sink}
close $fd
if {![llength $to_cfg]} {error "missing ACK completion path to configuration"}
foreach reg $receipts {
 if {[get_property NAME [get_clocks -of_objects [get_pins $reg/C]]] ne "rx_clk"} {error "wrong ACK clock $reg"}
}
puts "USB31_RECEIPT_FANOUT_PASS regs=[llength $receipts] config_sinks=[llength $to_cfg]"
set cut_receipts [get_cells -hier -quiet -filter {NAME =~ */br_connection_0/inst/start_ack_complete_reg* && IS_SEQUENTIAL}]
if {![llength $cut_receipts]} {error "missing handoff receipt"}
set cut_targets [get_pins -quiet -hier -filter {NAME =~ */axi_ad9361/inst/tx1_clean_reg*/R}]
if {![llength $cut_targets]} {error "missing DAC reset endpoints"}
set cut_origins [all_fanin -flat -startpoints_only -to $cut_targets]
set cut_hits [filter $cut_origins {NAME =~ */br_connection_0/inst/start_ack_complete_reg*/C}]
set cut_cfg [filter [all_fanout -flat -endpoints_only -from [get_pins -of_objects $cut_receipts -filter {REF_PIN_NAME == Q}]] {NAME =~ */BOARD_CTRL_AXI_0/inst/ctrl_axi/cfg/*}]
if {![llength $cut_cfg] || ![llength $cut_origins]} {error "incomplete control cone"}
puts "USB31_CUT_PROBE targets=[llength $cut_targets] cfg=[llength $cut_cfg] sources=[llength $cut_origins] hits=[llength $cut_hits]"
if {[llength $cut_hits]} {error "ACK still reaches DAC reset through combinational logic"}
puts USB31_CUT_PASS
puts OBC_AIR_SYNTH_PASS
close_project
