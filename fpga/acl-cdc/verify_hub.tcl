proc reset31_timing {stats group origin target period} {
 foreach kind {max min} {
  set to [get_pins $target]
  if {$origin eq ""} {
   set paths [get_timing_paths -quiet -delay_type $kind -to $to -max_paths 1]
  } else {
   set paths [get_timing_paths -quiet -delay_type $kind -from [get_cells $origin] -to $to -max_paths 1]
  }
  set path [br_sealed_cdc::single $paths $target]
  set a [get_property STARTPOINT_PIN $path];set b [get_property ENDPOINT_PIN $path];set req [get_property REQUIREMENT $path];set slack [get_property SLACK $path]
  set want [expr {$kind eq "max" ? $period : 0.0}]
  if {($origin ne "" && $a ne "$origin/C") || $b ne $target || $req!=$want || ![string is double -strict $slack] || $slack<=0 || [get_property STARTPOINT_CLOCK $path] ne [get_property ENDPOINT_CLOCK $path]} {error "timing $group $a $b $req $slack"}
  puts $stats "$group\t$kind\t$a\t$b\t$req\t$slack"
  if {[get_property ENDPOINT_CLOCK $path] ne [expr {$period == 10 ? "clk_fpga_0" : "rx_clk"}]} {error "reset clock $target"}
 }
}
proc reset31_prove {} {
set root {system_i/br_radio_reset/U0/ACTIVE_LOW_PR_OUT_DFF[0].FDRE_PER_N}
set copy ${root}_replica
set ref [file tail $root]
set seen [dict create]
set spec [dict create C [list BUFG system_i/axi_ad9361/inst/i_dev_if/i_clk/i_clk_gbuf/O] D [list LUT1 {system_i/br_radio_reset/U0/SEQ/ACTIVE_LOW_PR_OUT_DFF[0].FDRE_PER_N_i_1/O}] CE [list VCC system_i/br_radio_reset/U0/VCC/P] R [list GND system_i/br_radio_reset/U0/GND/G]]
foreach name [list $root $copy] role {origin replica} {
 set cell [br_sealed_cdc::single [get_cells -quiet $name] $name]
 if {[get_property NAME $cell] ne $name || [get_property REF_NAME $cell] ne "FDRE" || [get_property PRIMITIVE_TYPE $cell] ne "FLOP_LATCH.flop.FDRE" || ![get_property IS_PRIMITIVE $cell] || ![get_property IS_SEQUENTIAL $cell] || [get_property INIT $cell] ne "1'b0" || [br_sealed_cdc::clock_of $cell] ne "rx_clk"} {error "provenance $cell"}
 if {$role eq "replica" && [get_property ORIG_CELL_NAME $cell] ne $ref} {error "copy identity"}
 if {$role eq "origin" && [get_property ORIG_CELL_NAME $cell] ne ""} {error "origin identity"}
 foreach prop [list_property $cell] {
  if {[string match IS_*INVERTED $prop] && [get_property $prop $cell] ni {{} 1'b0 0}} {error "unexpected polarity $cell $prop"}
 }
 set pp [get_pins -of_objects $cell]
 if {[lsort [get_property REF_PIN_NAME $pp]] ne {C CE D Q R}} {error "pin set $name"}
 foreach pin $pp {
  set k [get_property REF_PIN_NAME $pin]
  if {![get_property IS_CONNECTED $pin] || [get_property IS_INVERTED $pin] ne "0"} {error "pin $pin polarity or connection"}
  if {$role eq "replica" && [get_property ORIG_PIN_NAME $pin] ne "$ref/$k"} {error "origin pin $pin"}
  set nets [get_nets -segments -of_objects $pin]
  if {$k eq "Q"} {
   if {[get_property DIRECTION $pin] ne "OUT"} {error "output $pin"}
   set sinks [get_pins -leaf -of_objects $nets -filter {DIRECTION == IN}]
   set counts($role) [llength $sinks]
   if {!$counts($role)} {error "unexpected fanout $pin"}
   foreach dest $sinks {
    if {[dict exists $seen $dest]} {error "duplicate load $dest"}
    dict set seen $dest $role
   }
  } else {
   if {[get_property DIRECTION $pin] ne "IN"} {error "input $pin"}
   set source [br_sealed_cdc::single [get_pins -leaf -of_objects $nets -filter {DIRECTION == OUT}] $pin]
   set driver [br_sealed_cdc::single [get_cells -of_objects $source] $source]
   lassign [dict get $spec $k] typ pname
   if {[get_property REF_NAME $driver] ne $typ || [get_property NAME $source] ne $pname} {error "driver $pin $source"}
   if {$role eq "origin"} {set segments($k) [lsort $nets]} elseif {$segments($k) ne [lsort $nets]} {error "different net $k"}
  }
 }
}
puts "RESET31_EQUIVALENT origin=$counts(origin) replica=$counts(replica) total=[dict size $seen]"
}
proc reset31_authorize {origin observed} {
set root {system_i/br_radio_reset/U0/ACTIVE_LOW_PR_OUT_DFF[0].FDRE_PER_N}
set copy ${root}_replica
 if {$origin ne "$root/Q" || $observed ne "$copy/Q"} {error "invalid radio reset source $origin $observed"}
 reset31_prove
}
proc check_shared_reset_routed {action filename} {
 if {$action ne "verify"} {error "verification only"}
set root {system_i/br_radio_reset/U0/ACTIVE_LOW_PR_OUT_DFF[0].FDRE_PER_N}
set copy ${root}_replica
 set observed {}
 foreach domain {axi radio} {
  foreach i {0 1} {
   set key ${domain}_from_radio_rstn_release
   set c [format {system_i/BR_RADIO_AXI_0/inst/resets/%s_reg[%d]} $key $i]
   set pin [br_sealed_cdc::single [get_pins -quiet $c/CLR] $c]
   set net [get_nets -segments -of_objects $pin]
   lappend observed [br_sealed_cdc::clear_source $net verify $key]
  }
 }
 set source [br_sealed_cdc::single [lsort -unique $observed] radio_reset_source]
 if {$source eq "$root/Q"} {
  check_shared_reset verify $filename
 } else {
  reset31_authorize $root/Q $source
  set original [info body check_shared_reset]
  if {[string first $root/Q $original] < 0 || [string first $root/Q $original] != [string last $root/Q $original]} {error "ambiguous radio reset reference"}
  set verified [string map [list $root/Q $source] $original]
  apply [list {action filename} $verified] verify $filename
 }
 set stats [open [file join [file dirname $filename] br_hub_reset_timing.tsv] {WRONLY CREAT EXCL}]
 puts $stats "group\tdelay\tstart\tend\treq\tslack"
 reset31_timing $stats origin {} $root/D 16
 if {$source eq "$copy/Q"} {reset31_timing $stats replica {} $copy/D 16}
foreach {domain period} {axi 10 radio 16} {
 foreach token {axi_rstn radio_rstn grant} {
  set name ${domain}_from_${token}_release
  set ff system_i/BR_RADIO_AXI_0/inst/resets/${name}_reg
  reset31_timing $stats $name [format {%s[0]} $ff] [format {%s[1]/D} $ff] $period
 }
}
close $stats
 puts "RESET31_VERIFIED radio=$source stages=4 chains=6"
}
