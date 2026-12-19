proc flush_sinks {ff} {
 return [get_pins -of_objects [get_nets -segments -of_objects [get_pins $ff/Q]] -filter {IS_LEAF && DIRECTION==IN}]
}
proc validate_flush {orig group} {
 set single [expr {[llength $group]==1 && [lindex $group 0] eq $orig}]
 if {!$single && [lsort $group] ne [lsort [list $orig ${orig}_replica]]} {error "flush membership"}
 if {[llength [lsort -unique [get_property LOC $group]]]!=1} {error "flush placement"}
 foreach ff $group {
  if {[get_property REF_NAME $ff] ne "FDPE" || [get_property INIT $ff] ne "1'b1" || [get_clocks -of_objects [get_pins $ff/C]] ne "rx_clk"} {error "flush cell $ff"}
  foreach n {C D CE PRE} {
   set net [get_nets -segments -of_objects [get_pins $ff/$n]]
   set driver [get_pins -of_objects $net -filter {IS_LEAF && DIRECTION==OUT}]
   if {[llength $driver]!=1 || ([info exists expected($n)] && $expected($n) ne $driver)} {error "flush mismatch $n"}
   set expected($n) $driver
  }
  set sides [expr {$single ? "r w" : ($ff eq $orig ? "r" : "w")}]
  set want {}
  foreach side $sides {foreach i {0 1 2} {lappend want [format {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue/%srst_reg[%d]/PRE} $side $i]}}
  if {[lsort [flush_sinks $ff]] ne [lsort $want]} {error "flush fanout $ff"}
 }
 if {$expected(PRE) ne {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/event_radio_reset_reg[2]/Q}} {error "PRE"}
 puts "FLUSH_VERIFIED registers=[llength $group]"
 return [dict create r $orig w [expr {$single ? $orig : "${orig}_replica"}]]
}
namespace eval usb13 {
 variable base system_i/BOARD_CTRL_AXI_0/inst
 proc regs {name count clock sync} {
  variable base
  set r [get_cells -quiet -filter {REF_NAME =~ FD*} $base/$name]
  if {[llength $r]!=$count} {error "register count $name expected $count got $r"}
  foreach c $r {
   if {$sync && ![get_property ASYNC_REG $c]} {error "sync $c"}
   if {[get_clocks -of_objects [get_pins $c/C]] ne $clock} {error "clock $c expected $clock"}
  }
  return $r
 }
 proc cross {phase a b n from to} {
  set src [regs $a $n $from 0];set dst [regs $b $n $to 1]
  if {$phase eq "apply"} {
   set_max_delay -datapath_only 8.0 -from $src -to $dst
   if {$n>1} {set_bus_skew 4.0 -from $src -to $dst}
  } else {
   set paths [get_timing_paths -from $src -to $dst -max_paths $n -nworst 1]
   if {[llength $paths]!=$n} {error "coverage $a $b"}
   set seen [dict create]
   foreach p $paths {
    set d [get_property ENDPOINT_PIN $p];set q [get_property STARTPOINT_PIN $p]
    dict set seen $d 1
    set slack [get_property SLACK $p]
    if {abs([get_property REQUIREMENT $p]-8.0)>0.001 || $slack<=0} {error "constraint $q $d $slack"}
    puts "QUEUE_PATH $q $d [get_property DATAPATH_DELAY $p] $slack"
   }
   if {[dict size $seen]!=$n} {error "duplicate endpoint $a"}
  }
 }
 proc run {phase} {
  variable base
  foreach {clk ns} {clk_fpga_0 10 rx_clk 16} {
   set c [get_clocks -quiet $clk]
   if {[llength $c]!=1 || abs([get_property PERIOD $c]-$ns)>0.001} {error "clock $clk $c"}
  }
  if {[llength [get_cells -quiet -hier -filter {NAME =~ *BOARD_CTRL_AXI_0* && REF_NAME =~ MMCME2*}]]} {error "unexpected probe clock"}
  foreach {q n w r} {ctrl_axi/queue 5 clk_fpga_0 rx_clk ctrl_axi/rx_queue 5 rx_clk clk_fpga_0 events/fifo 8 rx_clk clk_fpga_0} {
   foreach side {w r} {
    cross $phase $q/${side}gray_reg* $q/${side}1_reg* $n $w $r
    lassign [list $r $w] w r
   }
  }
  foreach {a b} {ctrl_axi/cfg/request_reg ctrl_axi/cfg/req_sync_reg[0] ctrl_axi/halt_reg halt_sync_reg[0] ctrl_axi/boot_request_reg ctrl_axi/boot_release_reg[0]} {
   cross $phase $a $b 1 clk_fpga_0 rx_clk
  }
  foreach {a b} {ctrl_axi/cfg/ack_reg ctrl_axi/cfg/ack_sync_reg[0] ctrl_axi/boot_done_reg ctrl_axi/boot_sync_reg[0] radio_status_reg[0] meta_status_reg[0] radio_status_reg[1] meta_status_reg[1] radio_status_reg[2] meta_status_reg[2] radio_status_reg[3] meta_status_reg[3]} {
   cross $phase $a $b 1 rx_clk clk_fpga_0
  }
  cross $phase fault_hold_reg* fault_meta_reg* 32 rx_clk clk_fpga_0
  cross $phase ctrl_axi/boot_hold_reg* ctrl_axi/boot_meta_reg* 22 rx_clk clk_fpga_0
  foreach {s clk} {w clk_fpga_0 r rx_clk} {
   regs ctrl_axi/queue/${s}rst_reg* 3 $clk 1
  }
  if {$phase eq "verify"} {chains;release}
  puts "QUEUE_RESET_${phase}_PASS"
  puts "QUEUE_${phase}_PASS endpoints=99 buses=8"
 }
}
proc qcheck {phase} {usb13::run $phase}
proc usb13::ff {regname} {
 set cell [get_cells -filter {REF_NAME =~ FD*} $regname]
 if {[llength $cell]!=1 || ![get_property ASYNC_REG $cell]} {error "sync $regname"}
 return $cell
}
proc usb13::check {src dst} {
 set a [ff $src]
 set b [ff $dst]
 set d [get_pins $dst/D]
 set q [get_pins -of_objects [get_nets -segments -of_objects $d] -filter {DIRECTION==OUT && IS_LEAF}]
 if {[llength $q]!=1 || $q ne "$src/Q"} {error "bad link $src $dst $q"}
 foreach t {min max} {
  set path [get_timing_paths -from $a -to $d -delay_type $t -max_paths 1]
  if {[llength $path]!=1 || [get_property SLACK $path]<=0} {error "timing $src $dst $t"}
  puts "CHAIN $src $dst $t [get_property SLACK $path] [get_property LOC $a] [get_property LOC $b]"
 }
}
proc usb13::chains {} {
foreach {q n} {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue 5 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/rx_queue 5 system_i/BOARD_CTRL_AXI_0/inst/events/fifo 8} {
 foreach s {w r} {
  for {set i 0} {$i<$n} {incr i} {check [format {%s/%s1_reg[%d]} $q $s $i] [format {%s/%s2_reg[%d]} $q $s $i]}
 }
}
foreach {prefix n} {system_i/BOARD_CTRL_AXI_0/inst/halt_sync 2 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/boot_sync 3 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/boot_release 3 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/cfg/req_sync 2 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/cfg/ack_sync 2 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/event_cpu_reset 3 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/event_radio_reset 3 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue/wrst 3 system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue/rrst 3} {
 for {set i 1} {$i<$n} {incr i} {check [format {%s_reg[%d]} $prefix [expr {$i-1}]] [format {%s_reg[%d]} $prefix $i]}
}
set meta [get_cells -filter {REF_NAME =~ FD*} system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/boot_meta_reg*]
set bits {}
foreach a $meta {
 if {![regexp {^system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/boot_meta_reg\[([0-9]+)\]$} $a -> i]} {error "name $a"}
 lappend bits $i
 check $a [format {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/boot_data_reg[%d]} $i]
}
puts "BOOT_BITS [lsort -integer $bits]"
if {[llength $bits]!=22} {error "boot bits"}
for {set i 0} {$i<32} {incr i} {check [format {system_i/BOARD_CTRL_AXI_0/inst/fault_meta_reg[%d]} $i] [format {system_i/BOARD_CTRL_AXI_0/inst/fault_sync_reg[%d]} $i]}
for {set i 0} {$i<4} {incr i} {check [format {system_i/BOARD_CTRL_AXI_0/inst/meta_status_reg[%d]} $i] [format {system_i/BOARD_CTRL_AXI_0/inst/cpu_status_reg[%d]} $i]}
puts CHAIN_DONE
}

proc usb13::source_check {dst src} {
 set net [get_nets -segments -of_objects [get_pins $dst]]
 set drivers [get_pins -of_objects $net -filter {IS_LEAF && DIRECTION==OUT}]
 if {[llength $drivers]!=1 || $drivers ne "$src/Q"} {error "driver $dst $drivers expected $src"}
 puts "DIRECT $src $dst"
}
proc usb13::release {} {
 set orig system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue_flush_reg
 set flush_sources [validate_flush $orig [get_cells -include_replicated_objects [list $orig]]]
source_check system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue_flush_reg/PRE {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/event_radio_reset_reg[2]}
foreach {s clk} {w clk_fpga_0 r rx_clk} {
 for {set i 0} {$i<3} {incr i} {
  source_check [format {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue/%srst_reg[%d]/PRE} $s $i] [dict get $flush_sources $s]
 }
 set src [format {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/queue/%srst_reg[2]} $s]
 set net [get_nets -segments -of_objects [get_pins $src/Q]]
 set loads [get_pins -of_objects $net -filter {IS_LEAF && (REF_PIN_NAME==PRE || REF_PIN_NAME==CLR)}]
 set counts [dict create cfg 0 queue 0 rx_queue 0 command 0]
 set cmdpins {}
 foreach dst $loads {
  if {![regexp {^system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/(cfg|queue|rx_queue|command)/} $dst -> block]} {error "unexpected $dst"}
  if {$block eq "command"} {lappend cmdpins [string range $dst [string length system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/command/] end]}
  dict incr counts $block
  set c [get_cells -of_objects $dst]
  set clock [get_clocks -of_objects [get_pins $c/C]]
  if {$clock ne $clk} {error "clock $dst $clock"}
 }
 check_command_loads $s $cmdpins
 if {![dict get $counts cfg] || ![dict get $counts queue]} {error "missing $counts"}
 foreach kind {min max} {
  set paths [get_timing_paths -from [get_cells $src] -to $loads -delay_type $kind -max_paths [llength $loads] -nworst 1]
  set seen [dict create];set worst 1000
  foreach p $paths {
   dict set seen [get_property ENDPOINT_PIN $p] 1
   set worst [expr {min($worst,[get_property SLACK $p])}]
  }
  if {[dict size $seen]!=[llength $loads] || $worst<=0} {error "coverage $src $kind [dict size $seen]/[llength $loads] slack $worst"}
  puts "RELEASE $s $kind $counts pins [dict size $seen] slack $worst"
 }
}
puts RESET_DONE

}
