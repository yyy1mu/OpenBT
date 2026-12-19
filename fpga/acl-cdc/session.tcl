namespace eval session15 {
 variable root system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/command
 proc reg {name i clock sync} {
  variable root
  set name $root/${name}_reg
  if {$i>=0} {append name [format {[%d]} $i]}
  set f [get_cells -quiet [list $name]]
  if {[llength $f]!=1 || ![string match FD* [get_property REF_NAME $f]]} {error "missing $name"}
  if {[get_clocks -of_objects [get_pins $f/C]] ne $clock} {error "domain $name"}
  if {$sync && ![get_property ASYNC_REG $f]} {error "sync $name"}
  return $f
 }
 proc direct {src dst single} {
  set n [get_nets -segments -of_objects [get_pins $src/Q]]
  set loads [get_pins -of_objects $n -filter {IS_LEAF && DIRECTION==IN}]
  if {[lsearch -exact $loads $dst/D]<0 || ($single && [llength $loads]!=1)} {error "connectivity $src $dst $loads"}
 }
 proc run {phase} {
  if {$phase ni {apply verify}} {error "phase $phase"}
  foreach {clk period} {clk_fpga_0 10 rx_clk 16} {
   if {abs([get_property PERIOD [get_clocks $clk]]-$period)>0.001} {error "clock $clk"}
  }
  set total 0
  foreach {a b c n s t} {command cmd_meta cmd_data 34 clk_fpga_0 rx_clk response rsp_meta rsp_data 6 rx_clk clk_fpga_0 request req_sync req_sync 1 clk_fpga_0 rx_clk ack ack_sync ack_sync 1 rx_clk clk_fpga_0} {
   set src {};set dst {}
   for {set i 0} {$i<$n} {incr i} {
    set q [reg $a [expr {$n==1 ? -1 : $i}] $s 0]
    set f [reg $b $i $t 1]
    direct $q $f 0
    lappend src $q;lappend dst $f
    foreach j [expr {$n==1 ? {1 2} : [list $i]}] {
     set g [reg $c $j $t 1]
     direct $f $g 1
     if {$phase eq "verify"} {
      foreach k {min max} {
       set p [get_timing_paths -from $f -to $g -delay_type $k -max_paths 1]
       if {[llength $p]!=1 || [get_property SLACK $p]<=0} {error "chain $k $f $g"}
      }
     }
     set f $g
    }
   }
   if {$phase eq "apply"} {
    set_max_delay -datapath_only 4.0 -from $src -to $dst
    if {$n>1} {set_bus_skew 4.0 -from $src -to $dst}
   } else {
    set paths [get_timing_paths -from $src -to $dst -max_paths $n -nworst 1]
    foreach key {STARTPOINT_PIN ENDPOINT_PIN} {
     if {[llength [lsort -unique [get_property $key $paths]]]!=$n} {error "coverage $a $key"}
    }
    foreach p $paths {
     if {[get_property REQUIREMENT $p]!=4.0 || [get_property SLACK $p]<=0} {error "constraint $p"}
     puts "SESSION_PATH [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p] [get_property SLACK $p]"
    }
   }
   incr total $n
  }
  if {$total!=42} {error "count $total"}
  puts "SESSION15_${phase}_PASS endpoints=$total buses=2"
 }
}
