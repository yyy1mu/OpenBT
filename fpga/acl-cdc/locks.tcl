proc check_lock_names {dir paths} {
 set low [string tolower $dir]
 set idx [expr {$dir eq "TX" ? 1 : 0}]
 set expected [list [format {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/sense_meta_reg[%d]/D} $idx] [format {system_i/BR_RADIO_AXI_0/inst/windows.%s_lock_sync_reg[0]/D} $low] [format {system_i/br_connection_0/inst/digital_radio.front/%s_lock_sync_reg[0]/D} $low]]
 if {[lsort $paths] ne [lsort $expected]} {error "unexpected $dir lock paths $paths"}
}
proc check_shared_locks {phase} {
 foreach {dir pad} {RX V13 TX U13} {
  set p [get_ports AD9361_${dir}_LOCK]
  if {[get_property PACKAGE_PIN $p] ne $pad} {error "lock pad $dir"}
  set pins [all_fanout -flat -endpoints_only -from $p]
  check_lock_names $dir [get_property NAME $pins]
  foreach pin $pins {
   set a [get_cells -of_objects $pin]
   set clk [expr {[string first digital_radio.front $pin]>=0 ? "rx_clk" : "clk_fpga_0"}]
   set d [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $a/Q]] -filter {DIRECTION == IN}]
   set expected [string map {sense_meta_reg lock_sync_reg {sync_reg[0]} {sync_reg[1]}} $pin]
   if {[llength $d]!=1 || [get_property NAME $d] ne $expected} {error "unexpected stage $pin $d"}
   set b [get_cells -of_objects $d]
   foreach c [list $a $b] {
    if {![get_property ASYNC_REG $c] || [get_clocks -of_objects [get_pins $c/C]] ne $clk} {error "bad sync $c"}
   }
   if {$phase eq "route"} {
    foreach kind {min max} {
     set t [get_timing_paths -delay_type $kind -from [get_pins $a/Q] -to $d -max_paths 1]
     if {[llength $t]!=1 || !([get_property SLACK $t]>0.0)} {error "missing or failing $kind $d"}
     puts "LOCK_SLACK $kind $d [get_property SLACK $t]"
    }
   }
  }
 }
 puts "LOCK_TOPOLOGY_PASS $phase"
}
