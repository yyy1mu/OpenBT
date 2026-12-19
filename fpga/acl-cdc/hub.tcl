proc check_shared_reset {action filename} {
 if {$action ni {apply verify}} {error "bad reset audit action"}
 set root system_i/BR_RADIO_AXI_0/inst/resets
 set regs [get_cells -hier -quiet -filter "IS_SEQUENTIAL && NAME =~ $root/*"]
 if {[llength $regs]!=12} {error "expected 12 reset flops, found $regs"}
 set lines [list [join {name source destination launch_clock capture_clock budget_ns delay_ns slack_ns} "\t"]]
 foreach {domain clk period} {axi clk_fpga_0 10.0 radio rx_clk 16.0} {
  foreach {src origin} {
   axi_rstn {system_i/sys_rstgen/U0/ACTIVE_LOW_PR_OUT_DFF[0].FDRE_PER_N/Q}
   radio_rstn {system_i/br_radio_reset/U0/ACTIVE_LOW_PR_OUT_DFF[0].FDRE_PER_N/Q}
   grant system_i/BR_RADIO_AXI_0/inst/guard/axi_grant_reg/Q
  } {
   set key ${domain}_from_${src}_release
   foreach i {0 1} {
    set c [format {%s/%s_reg[%d]} $root $key $i]
    if {$c ni $regs || ![get_property ASYNC_REG [get_cells $c]] || [br_sealed_cdc::clock_of [get_cells $c]] ne $clk} {error "wrong reset stage $c"}
    set net [get_nets -segments -of_objects [get_pins $c/CLR]]
    set source [br_sealed_cdc::clear_source $net $action $key]
    if {$source ne $origin} {error "wrong reset source $c $source expected $origin"}
    if {!$i} {set a $c} else {set b $c}
   }
   set d [get_pins $b/D]
   br_sealed_cdc::check_direct $a $d
   set loads [get_pins -leaf -of_objects [get_nets -segments -of_objects [get_pins $a/Q]] -filter {DIRECTION == IN}]
   if {[llength $loads]!=1 || [get_property NAME $loads] ne "$b/D"} {error "reset fanout $a $loads"}
   set values [br_sealed_cdc::measure [get_cells $a] [get_cells $b] $d $period $action]
   lappend lines [join [list $key $a $b $clk $clk $period {*}$values] "\t"]
  }
 }
 set out [open $filename w];puts $out [join $lines "\n"];close $out
 puts "SHARED_RESET_PASS $action chains=6 stages=12"
}
