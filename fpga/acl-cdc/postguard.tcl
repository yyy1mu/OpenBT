proc check_v2_board {} {
 set root system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi
 set trace [get_cells -quiet $root/trace]
 if {[llength $trace]!=1 || [get_property REF_NAME $trace] ne "obc_lock_trace"} {error "no trace"}
 foreach {name width level} {dac_data_i1* 16 GROUND dac_data_q1* 16 GROUND} {
  set pins [get_pins -quiet system_i/axi_ad9361/$name]
  if {[llength $pins]!=$width} {error "unexpected width $name"}
  foreach p $pins {
   set nets [get_nets -quiet -segments -of_objects $p]
   if {[llength $nets] && [lsort -unique [get_property TYPE $nets]] ne $level} {error "legacy input driven $p"}
   if {[llength [all_fanout -quiet -flat -endpoints_only -from $p]]} {error "legacy input active $p"}
  }
 }
 foreach {name level} {dac_tx1_mute SIGNAL dac_tx1_loopback_inhibit POWER} {
  set pin [get_pins system_i/axi_ad9361/$name]
  set nets [get_nets -segments -of_objects $pin]
  if {$name eq "dac_tx1_loopback_inhibit" && ![llength $nets]} {
   if {[llength $pin]!=1 || [llength [all_fanout -flat -quiet -endpoints_only -from $pin]]} {error "live inhibit"}
   set f [open [file join $::acl_dir .. preopt.txt]];set evidence [string trim [read $f]];close $f
   if {![string match {CONTROL_NET dac_tx1_loopback_inhibit POWER system_i/br_r1t1_io/<const1> *} $evidence]} {error "missing constant"}
   set sinks {}
   for {set i 0} {$i<24} {incr i} {
    set x [get_pins -quiet [format {system_i/axi_ad9361/inst/i_tx/i_tx_channel_%d/dac_data_int_reg[%d]/Q} [expr {$i/12}] [expr {$i%12}]]]
    if {[llength $x]!=1} {error "missing source pin $i"}
    set drv [get_pins -quiet -leaf -of_objects [get_nets -segments -of_objects $x] -filter {DIRECTION == OUT}]
    if {[llength $drv]!=1} {error "driver $i $drv"}
    set ends [all_fanout -flat -endpoints_only -from $drv]
    if {[llength $ends]!=1 || ![string match {system_i/axi_ad9361/inst/i_dev_if/tx_data_reg*/D} [lindex $ends 0]]} {error "unexpected sink $i $ends"}
    lappend sinks [lindex $ends 0]
   }
   if {[llength [lsort -unique $sinks]]!=24} {error "aliased DAC"}
   puts LOOPBACK_DISABLED_PASS
   continue
  }
  puts "CONTROL_NET $name [lsort -unique [get_property TYPE $nets]] $nets"
  if {[llength $pin]!=1 || [lsort -unique [get_property TYPE $nets]] ne $level} {error "bad control $name"}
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
set g system_i/br_r1t1_io/inst/mode_control/guard
set expected [lsort [get_property NAME [get_pins -hier -filter {NAME =~ system_i/axi_ad9361/inst/i_dev_if/tx_data_reg*/D}]]]
if {[llength $expected]!=24} {error "unexpected tx bank $expected"}
foreach n {safe br_mute cancel br_owned armed_reg/Q dac_mute session_valid packet_encrypted link_encrypted control_only rf_ready task_valid time_valid tx_slot packet_ready} {
 set p [get_pins $g/$n]; if {[llength $p]!=1} {error "missing $n"}
 set drv [get_pins -quiet -leaf -of_objects [get_nets -quiet -segments -of_objects $p] -filter {DIRECTION == OUT}]
 if {[llength $drv]!=1} {error "driver $n $drv"}
 if {$n in {task_valid packet_ready cancel br_owned}} {
  if {$n in {cancel br_owned}} {
   set other br_owned
   if {$drv ne "system_i/BR_RADIO_AXI_0/inst/guard/revocable_grant.radio_enable_reg/Q"} {error "wrong cancel driver $drv"}
  } else {
   set other packet_ready
   if {$drv ne "system_i/br_connection_0/inst/dual_scan.sink/tx_word_valid_INST_0/O"} {error "wrong task driver $drv"}
  }
  set alias [get_pins $g/$other]
  set origin [get_pins -leaf -of_objects [get_nets -segments -of_objects $alias] -filter {DIRECTION == OUT}]
  if {[llength $origin]!=1 || $origin ne $drv} {error "unexpected alias $n $origin"}
  set p $drv
 }
 if {$n eq "packet_encrypted"} {
  if {![regexp {^system_i/br_connection_0/inst/queued_tx\.arq/packet_encrypted_INST_0_comp_1/O$} $drv]} {error "unexpected encrypted origin $drv"}
  set p $drv
 }
 if {$n eq "control_only"} {
  if {![regexp {^system_i/br_connection_0/inst/reply_owner/control_only_INST_0(_comp)?(_[0-9]+)?/O$} $drv]} {error "unexpected control origin $drv"}
  set p $drv
 }
 if {$n in {cancel br_owned packet_encrypted control_only task_valid packet_ready}} {
  set mute_drv [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $g/dac_mute]] -filter {DIRECTION == OUT}]
  if {$n eq "control_only" && $drv eq "system_i/br_connection_0/inst/reply_owner/control_only_INST_0_comp_2/O" && [llength $mute_drv]==1 && [lsearch -exact [all_fanin -flat -to $mute_drv] $drv]<0} {
   set inv [get_pins system_i/br_connection_0/inst/reply_owner/control_only_INST_0_comp_1/O]
   if {[llength $inv]!=1} {error "missing inverse"}
   foreach pin [list $drv $inv] init {32'h00112011 32'hFFEEDFEE} {
    set cell [get_cells -of_objects $pin]
    if {[get_property REF_NAME $cell] ne "LUT5" || ![string equal -nocase [get_property INIT $cell] $init]} {error "wrong control LUT $cell"}
    set j 0
    foreach source {reply_owner/holding_stop_reg reply_owner/holding_sealed_reg authenticated_rx.stopped_reg reply_owner/holding_dm1_reg encrypted_owner_reg} {
     set inpin [get_pins $cell/I$j]
     set origin [get_pins -leaf -of_objects [get_nets -segments -of_objects $inpin] -filter {DIRECTION == OUT}]
     if {[llength $origin]!=1 || $origin ne "system_i/br_connection_0/inst/$source/Q"} {error "wrong input $inpin $origin"}
     incr j
    }
   }
   for {set j 0} {$j<32} {incr j} {
    if {((0x00112011 >> $j) & 1) == ((0xFFEEDFEE >> $j) & 1)} {error "control polarity $j"}
   }
   puts "CONTROL_INVERSE_PASS $drv $inv"
   set drv $inv
   set p $drv
  }
  if {[llength $mute_drv]!=1 || [lsearch -exact [all_fanin -flat -to $mute_drv] $drv]<0} {error "no mute path $n $drv"}
  puts "MUTE_PATH $n $drv"
 }
 set ends [filter [all_fanout -flat -endpoints_only -from $p] {NAME =~ */i_dev_if/tx_data_reg*/D}]
 if {[lsort [get_property NAME $ends]] ne $expected} {error "mismatch $n $ends"}
 puts "GUARD $n 24"
}
puts SECURE_TX_FANOUT_PASS

set dev system_i/axi_ad9361/inst/i_dev_if
proc reaches {pin expected} {
 set ends [all_fanout -flat -endpoints_only -from [get_pins $pin]]
 if {[lsearch -exact $ends $expected]<0} {error "unconnected $pin -> $expected [lrange $ends 0 2]"}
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
