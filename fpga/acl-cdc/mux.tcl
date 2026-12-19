proc slot_truth {roles init} {
 if {[lsort $roles] ne {diag radio sel} || ![regexp {^8'[hH]([0-9A-Fa-f]{2})$} $init _ hex]} {error "bad LUT $roles $init"}
 scan $hex %x value
 for {set i 0} {$i<8} {incr i} {
  set select [expr {($i >> [lsearch -exact $roles sel]) & 1}]
  set role [expr {$select ? "radio" : "diag"}]
  if {(($value >> $i)&1)!=(($i >> [lsearch -exact $roles $role])&1)} {error "wrong slot truth $roles $init $i"}
 }
}
proc slot_mux {cell bit} {
 set index [expr {$bit-1}]
 set diag [format {system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi/pin_slot_reg[%d]/Q} $index]
 set radio [format {system_i/br_connection_0/inst/digital_radio.front/tuner/active_slot_reg[%d]/Q} $index]
 set sel system_i/BR_RADIO_AXI_0/inst/guard/revocable_grant.radio_enable_reg/Q
 set roles {}
 foreach n {0 1 2} {
  set src [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $cell/I$n]] -filter {DIRECTION==OUT}]
  puts "SLOT_MUX_INPUT $bit $n $src"
  if {[llength $src]!=1} {error "slot input count $src"}
  set role [dict get [dict create $diag diag $radio radio $sel sel] [get_property NAME $src]]
  set ff [get_cells -of_objects $src]
  set clk [get_clocks -of_objects [get_pins $ff/C]]
  set want [expr {$role eq "diag" ? "clk_fpga_0" : "rx_clk"}]
  set period [expr {$role eq "diag" ? 10.0 : 16.0}]
  set init [expr {$role eq "sel" ? "1'b0" : "1'b1"}]
  if {[llength $clk]!=1 || [get_property NAME $clk] ne $want || abs([get_property PERIOD $clk]-$period)>0.0001 || [get_property INIT $ff] ne $init} {error "slot origin $src $clk [get_property INIT $ff]"}
  lappend roles $role
 }
 slot_truth $roles [get_property INIT $cell]
 puts "SLOT_MUX_PASS $bit $roles [get_property INIT $cell]"
}
