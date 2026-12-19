proc check_permit {phase} {
 set_param tcl.collectionResultDisplayLimit 100000
 set g system_i/BR_RADIO_AXI_0/inst/guard
 set b system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi
 set seen [get_cells -quiet $g/task_seen_reg]
 if {[llength $seen]!=1} {error "missing task_seen"}
 foreach c [list $seen $b/diag_stale_reg $b/park_word_reg] {
  set ff [get_cells -quiet $c]
  if {[llength $ff]!=1 || [get_clocks -of_objects [get_pins $ff/C]] ne "clk_fpga_0"} {error "permit register $c"}
 }
 set origins {}
 foreach {root first last} [list $g {active_sync_reg[0]} {active_sync_reg[1]}] {
  set a $root/$first;set z $root/$last
  set driver [all_fanin -flat -startpoints_only -to [get_pins $a/D]]
  if {$driver ne "$g/revocable_grant.radio_enable_reg/C"} {error "tx origin $a $driver"}
  set sinks [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $a/Q]] -filter {DIRECTION==IN}]
  if {[llength $sinks]!=1 || [lindex $sinks 0] ne "$z/D"} {error "metastable fanout $sinks"}
  foreach c [list $a $z] {
   if {![get_property ASYNC_REG [get_cells $c]] || [get_clocks -of_objects [get_pins $c/C]] ne "clk_fpga_0"} {error "sync $c"}
  }
  lappend origins $z/C
  set targets [all_fanout -flat -endpoints_only -from [get_pins $z/Q]]
  set sets($root) [lsort -unique [get_property NAME [get_cells -of_objects $targets]]]
 }
 set guard0 [format {%s/sense_guard_reg[0]} $b]
 set guard1 [format {%s/sense_guard_reg[1]} $b]
 foreach c [list $guard0 $guard1] {
  if {[get_clocks -of_objects [get_pins $c/C]] ne "clk_fpga_0"} {error "guard clock $c"}
 }
 if {[all_fanin -flat -startpoints_only -to [get_pins $guard1/D]] ne "$guard0/C"} {error "guard stages"}
 if {[llength [get_cells -quiet [format {%s/sense_meta_reg[2]} $b]]]} {error "extra synchronizer"}
 set board 0;set radio 0
 foreach c $sets($g) {
  if {[string match "$b/*" $c]} {incr board}
  if {[string match "$g/*" $c]} {incr radio}
 }
 puts "SHARED_LOADS board=$board guard=$radio"
 if {!$board || !$radio} {error "missing shared loads"}
 lappend origins $guard1/C
 foreach i {0 1 2} {
  set ff [get_cells [format {%s/pin_slot_reg[%d]} $b $i]]
  set pins [get_pins -of_objects $ff -filter {DIRECTION==IN && REF_PIN_NAME!=C}]
  set sources [get_property NAME [all_fanin -flat -startpoints_only -to $pins]]
  foreach s [concat $origins [list $seen/C $b/diag_stale_reg/C $g/axi_grant_reg/C]] {
   if {$s ni $sources} {error "slot $i missing $s"}
  }
  puts "PERMIT_SLOT $phase $i inputs=[llength $sources]"
 }
 puts "PERMIT_TOPOLOGY_PASS $phase"
}
