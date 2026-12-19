namespace eval br_acl_cdc {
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
            set anchor [get_cells -quiet -hier -regexp {^system_i/BR_RADIO_AXI_0/inst/acl_interface[./]mailbox_rx/offer_reg$}]
            if {[llength $anchor]!=1} {error "ACL expected one mailbox $anchor"}
            set prefix [string range [get_property NAME $anchor] 0 end-[string length offer_reg]]
        }
        set regs [dict create]
        foreach cell [get_cells -quiet -hier -filter "IS_SEQUENTIAL && NAME =~ ${prefix}*"] {
            set name [get_property NAME $cell]
            if {[string first $prefix $name]!=0 && $prefix ne ""} {continue}
            dict set regs [string range $name [string length $prefix] end] $cell
        }
        set bound 4.069010
        set rows {};set launch {};set capture {}
        foreach bank {held published} {
            if {[llength [dict keys $regs ${bank}_reg*]]!=226} {error "ACL incorrect $bank width"}
        }
        for {set i 0} {$i<226} {incr i} {
            set a [dict get $regs [format {held_reg[%d]} $i]]
            set b [dict get $regs [format {published_reg[%d]} $i]]
            lappend launch $a; lappend capture $b
            lappend rows [list data/$i $a $b rx_clk clk_fpga_0 $bound]
        }
        foreach {chain driver dest} {offer_sync offer clk_fpga_0 taken_sync taken clk_fpga_0 online_sync online clk_fpga_0 online_ack_sync online_ack rx_clk ack_sync ack rx_clk} {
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
        if {[llength $rows]!=236} {error "ACL path count"}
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
        puts "BR_ACL_RX_CDC_${action}_PASS paths=236 data=226 control=5 sync=5"
    }
}
