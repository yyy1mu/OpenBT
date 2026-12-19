proc check_v2_board {} {
 set root system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi
 set trace [get_cells -quiet $root/trace]
 if {[llength $trace]!=1 || [get_property REF_NAME $trace] ne "obc_lock_trace"} {error "no trace"}
 foreach {name width level} {dac_data_i1* 16 GROUND dac_data_q1* 16 GROUND} {
  set pins [get_pins -quiet system_i/axi_ad9361/$name]
  if {[llength $pins]!=$width} {error "unexpected width $name"}
  foreach p $pins {
   set nets [get_nets -segments -of_objects $p]
   if {![llength $nets] || [lsort -unique [get_property TYPE $nets]] ne $level} {error "bad DAC constant $p"}
  }
 }
 foreach {name level} {dac_tx1_mute SIGNAL dac_tx1_loopback_inhibit POWER} {
  set pin [get_pins system_i/axi_ad9361/$name]
  set nets [get_nets -segments -of_objects $pin]
  puts "CONTROL_NET $name [lsort -unique [get_property TYPE $nets]] $nets"
  if {[llength $pin]!=1 || [lsort -unique [get_property TYPE $nets]] ne $level} {error "bad control $name"}
  if {$name eq "dac_tx1_loopback_inhibit"} {
   set proof [open [file join $::acl_dir .. preopt.txt] {WRONLY CREAT EXCL}]
   puts $proof "CONTROL_NET $name POWER $nets"
   close $proof
  }
  set control($name) [lsort [get_property NAME $nets]]
 }
 if {"system_i/br_r1t1_io/inst/mode_control/guard/dac_mute" ni $control(dac_tx1_mute) || "system_i/tx_monitor/inst/mute" ni $control(dac_tx1_mute)} {error "mute origin or monitor missing"}
 puts V2_BOARD_DAC_PASS
 foreach i {0 1} {
  set a [get_cells [format {%s/sense_meta_reg[%d]} $root $i]]
  set b [get_cells [format {%s/lock_sync_reg[%d]} $root $i]]
  foreach c [list $a $b] {
   if {[llength $c]!=1 || ![get_property ASYNC_REG $c]} {error "missing sync $i"}
  }
  set loads [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $a/Q]] -filter {DIRECTION == IN}]
  if {[llength $loads]!=1 || [get_property NAME $loads] ne "$b/D"} {error "extra sync load $loads"}
  if {$i<2} {
   set src [all_fanin -flat -startpoints_only -to [get_pins $a/D]]
   set expected [lindex {AD9361_RX_LOCK AD9361_TX_LOCK} $i]
   if {[llength $src]!=1 || [get_property NAME $src] ne $expected} {error "unexpected lock input $i $src"}
  }
 }
 puts V2_BOARD_SYNC_PASS
 foreach i {0 1 2} {
  set c [get_cells [format {%s/pin_slot_reg[%d]} $root $i]]
  if {[llength $c]!=1 || [get_property INIT $c] ne "1'b1"} {error "V2_BOARD_BAD_INIT $i"}
 }
 puts V2_BOARD_INIT_PASS
}

proc check_tx_v2 {} {
set guard system_i/br_r1t1_io/inst/mode_control/guard
set dev system_i/axi_ad9361/inst/i_dev_if
proc reaches {pin expected} {
 set ends [all_fanout -flat -endpoints_only -from [get_pins $pin]]
 if {[lsearch -exact $ends $expected]<0} {error "unconnected $pin -> $expected [lrange $ends 0 2]"}
}
foreach n {br_mute cancel br_owned armed_reg/Q} {
 set ends [filter [all_fanout -flat -endpoints_only -from [get_pins $guard/$n]] {NAME =~ */i_dev_if/tx_data_reg*/D}]
 if {[llength $ends]!=24} {error "guard $n"}
 puts "CONTROL $n 24"
}
foreach {lane ch} {i 0 q 1} {
 for {set i 0} {$i<12} {incr i} {
  set reg [format {system_i/axi_ad9361/inst/i_tx/i_tx_channel_%d/dac_data_out_int_reg[%d]} $ch $i]
  foreach stem {br_tx fast_dac} {reaches [format {%s/%s_%s[%d]} $guard $stem $lane [expr {$i+4}]] $reg/D}
  set frontier [list $reg];set visited {};set found {}
  for {set depth 0} {$depth<16 && [llength $frontier]} {incr depth} {
   set next {}
   foreach cell $frontier {
    if {[dict exists $visited $cell]} continue
    dict set visited $cell 1
    foreach pin [all_fanout -flat -endpoints_only -from [get_pins $cell/Q]] {
     if {[regexp {/g_tx_data\[([0-5])\].*/i_tx_data_oddr/D([12])$} $pin _ bit edge]} {lappend found $bit:$edge;continue}
     if {[regexp {^(system_i/axi_ad9361/inst/(i_tx/|i_dev_if/).*_reg\[[0-9]+\])/D$} $pin _ dest]} {lappend next $dest}
    }
   }
   set frontier $next
  }
  if {$i==0} {puts "VISIT $lane [dict keys $visited]"}
  puts "TRACE $lane $i $found"
  if {$found ne [format {%d:%d} [expr {$i%6}] [expr {$ch+1}]]} {error "lost $lane $i"}
 }
}
for {set i 0} {$i<6} {incr i} {
 set out [format {%s/g_tx_data[%d].i_tx_data/i_tx_data_oddr/Q} $dev $i]
 foreach side {n p} {reaches $out [format {tx_data_out_%s[%d]} $side $i]}
}
puts TX_TRACE_PASS

}
