namespace eval br_acl_tx_cdc {
    proc clock {cell} {
        set pin [get_pins -quiet -of_objects $cell -filter {REF_PIN_NAME == C}]
        set c [get_clocks -quiet -of_objects $pin]
        if {[llength $c]!=1} {error "ACL ambiguous clock $cell"}
        return [get_property NAME $c]
    }
    proc audit {scope action filename} {
        if {$scope ni {ooc board} || $action ni {apply verify}} {error "Invalid ACL audit $scope/$action"}
        foreach {clk period} {rx_clk 16.000 clk_fpga_0 10.000} {
            set c [get_clocks -quiet $clk]
            if {[llength $c]!=1 || abs([get_property PERIOD $c]-$period)>0.001} {error "ACL unexpected clock $clk"}
        }
        set prefix ""
        if {$scope eq "board"} {
            set anchor [get_cells -quiet -hier -regexp {^system_i/BR_RADIO_AXI_0/inst/acl_tx_interface[./]mailbox_tx/request_reg$}]
            if {[llength $anchor]!=1} {error "ACL expected one mailbox $anchor"}
            set prefix [string range [get_property NAME $anchor] 0 end-[string length request_reg]]
        }
        set regs [dict create]
        foreach cell [get_cells -quiet -hier -filter "IS_SEQUENTIAL && NAME =~ ${prefix}*"] {
            set name [get_property NAME $cell]
            if {[string first $prefix $name]!=0 && $prefix ne ""} {continue}
            dict set regs [string range $name [string length $prefix] end] $cell
        }
        set bound 4.069010
        set rows {};set launch {};set capture {}
        set omitted {}
        if {$scope eq "board" && $action eq "verify" && [llength [dict keys $regs held_reg*]]==226} {
            foreach i {0 1 2 3} {
                set bit [expr {$i+225}]
                foreach bank {held published} {
                    if {[dict exists $regs [format {%s_reg[%d]} $bank $bit]]} {error "unexpected surviving bit $bank $bit"}
                }
                set old [get_pins -quiet [format {system_i/br_connection_0/tx_sealed_meta[%d]} $i]]
                set new [get_pins -quiet [format {system_i/br_connection_0/air_meta[%d]} $i]]
                if {[llength $old]!=1 || [llength $new]!=1} {error "missing metadata boundary $i"}
                if {[llength [all_fanout -flat -endpoints_only -from $old]] || [llength [get_pins -quiet -leaf -of_objects [get_nets -quiet -segments -of_objects $old] -filter {DIRECTION == OUT}]]} {error "legacy metadata still driven $i"}
                set driver [get_pins -leaf -of_objects [get_nets -segments -of_objects $new] -filter {DIRECTION == OUT}]
                set name [format {held_fields_reg[%d]} [expr {11+$i}]]
                if {$i==3} {set name held_seqn_reg}
                if {[llength $driver]!=1 || [get_property NAME $driver] ne "system_i/BOARD_CTRL_AXI_0/inst/tx/$name/Q" || ![llength [all_fanout -flat -endpoints_only -from $new]]} {error "invalid air metadata source $i $driver"}
                lappend omitted $bit
            }
            set flag [get_pins -quiet {system_i/br_connection_0/tx_sealed_meta[4]}]
            if {[llength $flag]!=1 || ![llength [all_fanout -flat -endpoints_only -from $flag]]} {error "legacy flag missing"}
        }
        set width [expr {230-[llength $omitted]}]
        foreach bank {held published} {
            if {[llength [dict keys $regs ${bank}_reg*]]!=$width} {error "ACL incorrect $bank width"}
        }
        for {set i 0} {$i<230} {incr i} {
            if {$i in $omitted} continue
            set a [dict get $regs [format {held_reg[%d]} $i]]
            set b [dict get $regs [format {published_reg[%d]} $i]]
            lappend launch $a; lappend capture $b
            lappend rows [list data/$i $a $b clk_fpga_0 rx_clk $bound]
        }
        foreach {chain driver dest} {request_sync request rx_clk done_sync done clk_fpga_0 refused_sync refused clk_fpga_0 aborted_sync aborted clk_fpga_0} {
            if {[llength [dict keys $regs ${chain}_reg*]]!=2} {error "ACL expected two stages $chain"}
            set first [dict get $regs [format {%s_reg[0]} $chain]]
            set second [dict get $regs [format {%s_reg[1]} $chain]]
            foreach stage [list $first $second] {
                if {![get_property ASYNC_REG $stage]} {error "ACL missing ASYNC_REG $stage"}
            }
            if {$driver ne "-"} {
                set src [expr {$dest eq "rx_clk" ? "clk_fpga_0" : "rx_clk"}]
                lappend rows [list $chain/0 [dict get $regs ${driver}_reg] $first $src $dest $bound]
            }
            lappend rows [list $chain/1 $first $second $dest $dest [get_property PERIOD [get_clocks $dest]]]
        }
        if {[llength $rows]!=$width+8} {error "ACL path count"}
        set lines [list [join {name source destination launch_clock capture_clock budget_ns delay_ns slack_ns} "\t"]]
        foreach row $rows {
            lassign $row id a b tx rx budget
            if {[clock $a] ne $tx || [clock $b] ne $rx} {error "ACL wrong clock $id"}
            set d [get_pins -quiet -of_objects $b -filter {REF_PIN_NAME == D}]
            set q [get_pins -quiet -leaf -of_objects [get_nets -of_objects $d -segments] -filter {DIRECTION == OUT}]
            if {[llength $d]!=1 || [llength $q]!=1 || [get_property NAME $q] ne "$a/Q"} {error "ACL wrong driver $id $q -> $d"}
            if {$action eq "verify"} {
                set path [get_timing_paths -quiet -from $a -to $b -delay_type max -max_paths 1]
                if {[llength $path]!=1 || [get_property STARTPOINT_PIN $path] ne "$a/C" || [get_property ENDPOINT_PIN $path] ne "$b/D"} {error "ACL missing path $id"}
                set req [get_property REQUIREMENT $path]
                set delay [get_property DATAPATH_DELAY $path]
                set slack [get_property SLACK $path]
                if {abs($req-$budget)>0.001} {error "ACL wrong requirement $id got=$req expected=$budget"}
                if {$delay<=0 || $delay>=$budget || $slack<0} {error "ACL timing failure $id delay=$delay slack=$slack"}
                lappend row $delay $slack
            }
            lappend lines [join $row "\t"]
        }
        if {$action eq "apply"} {set_bus_skew $bound -from $launch -to $capture}
        set f [open $filename w];puts $f [join $lines "\n"];close $f
        puts "BR_ACL_TX_CDC_${action}_PASS paths=[llength $rows] data=$width control=4 sync=4 omitted=$omitted"
    }
}
