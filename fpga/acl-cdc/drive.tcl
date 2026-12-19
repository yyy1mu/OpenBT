source [file join [file dirname [file normalize [info script]]] mux.tcl]
proc check_slot_drivers {} {
 set sources {};set failures {}
 foreach {bit pad} {0 T10 1 Y12 2 Y13 3 V11} {
  set p [get_ports [format {AD9361_CTRL_IN[%d]} $bit]]
  if {[llength $p]!=1 || [get_property PACKAGE_PIN $p] ne $pad} {error "unexpected CTRL_IN pin $bit"}
  set buf [get_cells -of_objects [get_pins -leaf -of_objects [get_nets -of_objects $p]]]
  if {[llength $buf]!=1 || [get_property REF_NAME $buf] ne "OBUF"} {error "unexpected buffer $p $buf"}
  set pin [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $buf/I]] -filter {DIRECTION == OUT}]
  if {[llength $pin]!=1} {error "ambiguous driver $p $pin"}
  set cell [get_cells -of_objects $pin];set kind [get_property REF_NAME $cell]
  puts "SLOT_PIN $bit $pad $kind $pin"
  if {!$bit} {
   if {$kind ne "GND"} {error "CTRL_IN0 not zero"}
   continue
  }
  if {$kind ne "LUT3" || [get_property REF_PIN_NAME $pin] ne "O"} {error "missing slot mux $bit $kind"}
  slot_mux $cell $bit
  lappend sources $cell
 }
 if {[llength $failures]} {error "COMBINATIONAL_SLOT_DRIVERS $failures"}
 if {[llength [lsort -unique $sources]]!=3} {error "shared slot register"}
 puts SLOT_JOIN_PASS
}

proc check_uart_chain {} {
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
}
check_uart_chain
