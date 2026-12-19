namespace eval br_scan_cdc {
    proc clock {cell} {
        set pin [get_pins -quiet -of_objects $cell -filter {REF_PIN_NAME == C}]
        set c [get_clocks -quiet -of_objects $pin]
        if {[llength $c]!=1} {error "Scan ambiguous clock $cell"}
        return [get_property NAME $c]
    }
    proc audit {scope action filename} {
        if {$scope ni {ooc board} || $action ni {apply verify}} {error "Invalid Scan audit $scope/$action"}
        foreach {clk period} {rx_clk 16.000 clk_fpga_0 10.000} {
            set c [get_clocks -quiet $clk]
            if {[llength $c]!=1 || abs([get_property PERIOD $c]-$period)>0.001} {error "Scan unexpected clock $clk"}
        }
        set root [expr {$scope eq "board" ? "system_i/BR_RADIO_AXI_0/inst/" : "inst/"}]
        set expected {scan scan_interface 0 32 32 control inquiry_control_interface 1 27 27 seed inquiry_seed_interface 0 16 16 cod local_cod_interface 0 24 32}
        set found [get_cells -quiet -hier -filter "IS_SEQUENTIAL && NAME =~ ${root}*mailbox*/published_reg* && NAME !~ *mailbox_rx/* && NAME !~ *mailbox_tx/*"]
        if {[llength $found]!=99} {error "Scan expected 99 published bits, found [llength $found]"}
        set lines [list [join {name source destination launch_clock capture_clock budget_ns delay_ns slack_ns} "\t"]]
        set groups {}
        foreach {tag iface low width heldWidth} $expected {
            set pattern [format {^%s%s[./]mailbox_%s/request_reg$} $root $iface $tag]
            set anchor [get_cells -quiet -hier -regexp $pattern]
            if {[llength $anchor]!=1} {error "Scan expected one mailbox $tag $anchor"}
            set prefix [string range [get_property NAME $anchor] 0 end-[string length request_reg]]
            set regs [dict create]
            foreach cell [get_cells -quiet -hier -filter "IS_SEQUENTIAL && NAME =~ ${prefix}*"] {
                set name [get_property NAME $cell]
                if {[string first $prefix $name]!=0} {continue}
                dict set regs [string range $name [string length $prefix] end] $cell
            }
            if {[llength [dict keys $regs held_reg*]]!=$heldWidth || [llength [dict keys $regs published_reg*]]!=$width} {
                error "Scan incorrect $tag width"
            }
            for {set i $low} {$i<$low+$heldWidth} {incr i} {
                set reg [dict get $regs [format {held_reg[%d]} $i]]
                if {[clock $reg] ne "clk_fpga_0"} {error "Scan wrong held clock $reg"}
            }
            lassign [bank $tag $regs $low $width $action] rows launch capture
            lappend groups [list $launch $capture]
            lappend lines {*}$rows
        }
        if {[llength $lines]!=116 || [llength $groups]!=4} {error "Scan 08 audit size"}
        if {$action eq "apply"} {
            foreach group $groups {
                lassign $group launch capture
                set_bus_skew 4.069010 -from $launch -to $capture
            }
        }
        set f [open $filename w];puts $f [join $lines "\n"];close $f
        puts "BR_SCAN_CDC_${action}_PASS paths=115 data=99 control=8 sync=8"
    }
    proc bank {tag regs low width action} {
        set lines {}
        set bound 4.069010
        set rows {};set launch {};set capture {}
        for {set i $low} {$i<$low+$width} {incr i} {
            set a [dict get $regs [format {held_reg[%d]} $i]]
            set b [dict get $regs [format {published_reg[%d]} $i]]
            lappend launch $a; lappend capture $b
            lappend rows [list data/$i $a $b clk_fpga_0 rx_clk $bound]
        }
        foreach {chain driver dest} {request_sync request rx_clk done_sync done clk_fpga_0} {
            if {[llength [dict keys $regs ${chain}_reg*]]!=2} {error "Scan expected two stages $chain"}
            set first [dict get $regs [format {%s_reg[0]} $chain]]
            set second [dict get $regs [format {%s_reg[1]} $chain]]
            foreach stage [list $first $second] {
                if {![get_property ASYNC_REG $stage]} {error "Scan missing ASYNC_REG $stage"}
            }
            if {$driver ne "-"} {
                set src [expr {$dest eq "rx_clk" ? "clk_fpga_0" : "rx_clk"}]
                lappend rows [list $chain/0 [dict get $regs ${driver}_reg] $first $src $dest $bound]
            }
            lappend rows [list $chain/1 $first $second $dest $dest [get_property PERIOD [get_clocks $dest]]]
        }
        if {[llength $rows]!=$width+4} {error "Scan path count"}
        foreach row $rows {
            lset row 0 "$tag/[lindex $row 0]"
            lassign $row id a b tx rx budget
            if {[clock $a] ne $tx || [clock $b] ne $rx} {error "Scan wrong clock $id"}
            set d [get_pins -quiet -of_objects $b -filter {REF_PIN_NAME == D}]
            set q [get_pins -quiet -leaf -of_objects [get_nets -of_objects $d -segments] -filter {DIRECTION == OUT}]
            if {[llength $d]!=1 || [llength $q]!=1 || [get_property NAME $q] ne "$a/Q"} {error "Scan wrong driver $id $q -> $d"}
            if {$action eq "verify"} {
                set path [get_timing_paths -quiet -from $a -to $b -delay_type max -max_paths 1]
                if {[llength $path]!=1 || [get_property STARTPOINT_PIN $path] ne "$a/C" || [get_property ENDPOINT_PIN $path] ne "$b/D"} {error "Scan missing path $id"}
                set req [get_property REQUIREMENT $path]
                set delay [get_property DATAPATH_DELAY $path]
                set slack [get_property SLACK $path]
                if {abs($req-$budget)>0.001} {error "Scan wrong requirement $id got=$req expected=$budget"}
                if {$delay<=0 || $delay>=$budget || $slack<0} {error "Scan timing failure $id delay=$delay slack=$slack"}
                lappend row $delay $slack
            }
            lappend lines [join $row "\t"]
        }
        return [list $lines $launch $capture]
    }
}
