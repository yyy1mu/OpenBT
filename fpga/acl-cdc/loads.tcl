proc check_command_loads {side actual} {
 set expected {}
 switch -- $side {
  w {set vectors {ack_sync 3 command 34 result 6};set bits {request valid waiting}}
  r {set vectors {req_sync 3 response 6};set bits {ack hold confirming}}
  default {error "side $side"}
 }
 foreach {name width} $vectors {
  for {set i 0} {$i<$width} {incr i} {lappend expected [format {%s_reg[%d]/CLR} $name $i]}
 }
 foreach name $bits {lappend expected ${name}_reg/CLR}
 if {[lsort $actual] ne [lsort $expected]} {error "bad command reset pins $side $actual"}
 puts "COMMAND_RESET_PASS $side [llength $actual]"
}
