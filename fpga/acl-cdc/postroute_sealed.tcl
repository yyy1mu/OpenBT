namespace eval br_postroute_sealed {
    proc single {items label} {
        if {[llength $items]!=1} {error "sealed: expected one $label, got $items"}
        return [lindex $items 0]
    }
    proc clock_of {cell} {
        set pin [single [get_pins -quiet -of_objects $cell -filter {REF_PIN_NAME == C}] "$cell/C"]
        return [get_property NAME [single [get_clocks -quiet -of_objects $pin] "clock $cell"]]
    }
    proc indexed {regs name i} {
        return [dict get $regs [format {%s_reg[%d]} $name $i]]
    }
    proc check_direct {a d} {
        set nets [get_nets -quiet -segments -of_objects $d]
        set q [single [get_pins -quiet -leaf -of_objects $nets -filter {DIRECTION == OUT}] "driver of $d"]
        if {[get_property NAME $q] ne "$a/Q"} {error "sealed: wrong driver $q -> $d expected $a/Q"}
    }
    proc check_cone {pin expected} {
        set cone [all_fanin -flat -startpoints_only -only_cells -to $pin]
        if {![llength $cone]} {error "sealed: missing cone $pin"}
        set crossing {}
        foreach c $cone {
            if {[clock_of $c] ne "rx_clk"} {lappend crossing [get_property NAME $c]}
        }
        if {[llength $crossing]!=[llength $expected] || [lindex $crossing 0] ne [lindex $expected 0]} {
            error "sealed: wrong asynchronous inputs $pin: $crossing expected $expected"
        }
    }
    proc measure {a b d budget action} {
        set p [single [get_timing_paths -quiet -from $a -to $d -delay_type max -max_paths 1] "timing $a -> $b"]
        if {[get_property STARTPOINT_PIN $p] ne "$a/C" || [get_property ENDPOINT_PIN $p] ne "$b/D"} {error "sealed: wrong endpoints $a -> $b"}
        set req [get_property REQUIREMENT $p]
        if {abs($req-$budget)>0.00051} {error "sealed: wrong budget $a -> $b $req vs $budget"}
        if {$action eq "apply"} {return {}}
        set delay [get_property DATAPATH_DELAY $p]
        set slack [get_property SLACK $p]
        if {![string is double -strict $delay] || ![string is double -strict $slack] || $delay<=0 || $delay>=$budget || $slack<0} {
            error "sealed: timing failure $a -> $b delay=$delay slack=$slack"
        }
        return [list $delay $slack]
    }
    proc constant_grant {action name init sources} {
        set q system_i/BR_RADIO_AXI_0/inst/guard/axi_grant_reg/Q
        set one [list VCC system_i/br_connection_0/VCC/P]
        set zero [list GND system_i/air_zero_1/GND/G]
        if {$action ne "apply" || $name ne "grant_ok" || $init ne "8'h7F" || $sources ne [list $one $zero [list FDCE $q]]} {
            error "UNSAFE_RESET $action $name $init $sources"
        }
        return CONSTANT_CLEAR
    }
    proc clear_source {net action name} {
        set inv [single [get_cells -quiet -of_objects [get_pins -quiet -leaf -of_objects $net -filter {DIRECTION == OUT}]] "clear inverter $net"]
        if {$action eq "verify" && $name eq "grant_ok" && [get_property REF_NAME $inv] eq "VCC" && [get_property NAME $inv] eq "system_i/BR_RADIO_AXI_0/inst/guard/VCC_1"} {return CONSTANT_CLEAR}
        if {[get_property REF_NAME $inv] eq "LUT3"} {
            set pins [get_pins -quiet -of_objects $inv -filter {DIRECTION == IN}]
            if {[llength $pins]!=3} {error "UNSAFE_RESET wrong input count $inv"}
            set sources {}
            foreach pin_name {I0 I1 I2} {
                set pin [single [get_pins -quiet -of_objects $inv -filter "REF_PIN_NAME == $pin_name"] "$inv/$pin_name"]
                set nets [get_nets -segments -of_objects $pin]
                set driver [single [get_pins -quiet -leaf -of_objects $nets -filter {DIRECTION == OUT}] "driver $pin"]
                set cell [single [get_cells -of_objects $driver] "source $driver"]
                lappend sources [list [get_property REF_NAME $cell] [get_property NAME $driver]]
            }
            set q [constant_grant $action $name [get_property INIT $inv] $sources]
            puts "BR_SEALED_DISABLED $inv $q"
            return $q
        }
        if {[get_property REF_NAME $inv] ne "LUT1" || [get_property INIT $inv] ne "2'h1"} {error "UNSAFE_RESET $inv [get_property REF_NAME $inv]"}
        set pin [single [get_pins -of_objects $inv -filter {DIRECTION == IN}] "inverter input $inv"]
        set nets [get_nets -segments -of_objects $pin]
        set drivers [get_pins -quiet -leaf -of_objects $nets -filter {DIRECTION == OUT}]
        if {![llength $drivers]} {return [get_property NAME [single [get_ports -quiet -of_objects $nets] "clear source $inv"]]}
        set q [single $drivers "source $inv"]
        set c [single [get_cells -of_objects $q] "driver $q"]
        if {![get_property IS_SEQUENTIAL $c] || [get_property REF_PIN_NAME $q] ne "Q"} {error "UNSAFE_RESET $q"}
        return [get_property NAME $q]
    }
    proc check_reset {regs prefix action} {
        set shared [indexed $regs ${prefix}release_sync 1]
        foreach {name port board} {
            axi_run - - radio_run - -
            grant_ok grant CONSTANT_CLEAR
        } {
            set expected $port
            if {$prefix ne ""} {set expected $board}
            if {$port eq "-"} {set expected "$shared/Q"}
            foreach i {0 1} {
                set c [indexed $regs ${prefix}$name $i]
                set clr [single [get_pins -quiet -of_objects $c -filter {REF_PIN_NAME == CLR}] "$c/CLR"]
                set src [clear_source [get_nets -segments -of_objects $clr] $action $name]
                if {$src ne $expected} {error "sealed: $clr got $src expected $expected"}
            }
        }
    }
    proc audit {action filename} {
        if {$action ni {apply verify}} {error "sealed: action $action"}
        foreach {clk period} {rx_clk 16.0 clk_fpga_0 10.0} {
            set obj [single [get_clocks -quiet $clk] $clk]
            if {abs([get_property PERIOD $obj]-$period)>0.001} {error "sealed: period $clk"}
        }
        set regs [dict create];set async {}
        set base system_i/BR_RADIO_AXI_0/inst/
        foreach c [get_cells -quiet -hier -filter "IS_SEQUENTIAL && NAME =~ ${base}*"] {
            set n [string range [get_property NAME $c] [string length $base] end]
            if {[regexp {^acl_interface[./]mailbox_rx/((epoch_held|captured_epoch)_reg.*)$} $n -> k]} {
                set key epoch/$k
            } elseif {[regexp {^sealed_rx_interface[./](.*)$} $n -> key]} {
                if {[string is true -strict [get_property ASYNC_REG $c]]} {lappend async $c}
            } else {continue}
            if {[dict exists $regs $key]} {error "sealed: duplicate $key"}
            dict set regs $key $c
        }
        set limit 4.069010
        set rows {};set buses {};set sync {}
        if {$action ne "verify"} {error "postroute only"}
        foreach bank {epoch/* failed_* mailbox/to_radio/held* mailbox/to_radio/ddata* mailbox/to_host/req_reg* mailbox/to_host/ack_s*} {
            if {[llength [dict keys $regs $bank]]} {error "unexpected bank $bank"}
        }
        foreach k {held ddata} {
            if {[llength [dict keys $regs mailbox/to_host/${k}_reg*]]!=243} {error "sealed width $k"}
        }
        set hp mailbox/to_host/
        for {set i 0} {$i<244} {incr i} {
            if {$i==176} {continue}
            set a [indexed $regs ${hp}held $i]
            set b [indexed $regs ${hp}ddata $i]
            if {[get_property REF_NAME $a] ne "FDCE"} {error "unexpected held FF $a"}
            foreach pin {D CE} {
                set net [single [get_nets -of_objects [get_pins $a/$pin]] "$a/$pin"]
                if {[get_property TYPE $net] ne "GROUND"} {error "held active $a/$pin $net"}
            }
            lappend rows [list to_host/$i $a $b rx_clk clk_fpga_0 $limit]
        }
        set a [dict get $regs ${hp}req_d1_reg]
        if {[get_property TYPE [single [get_nets -of_objects [get_pins $a/D]] req]] ne "GROUND"} {error "host request active"}
        set b [dict get $regs ${hp}req_d2_reg]
        lappend sync $a $b
        lappend rows [list to_host/req/1 $a $b clk_fpga_0 clk_fpga_0 10.0]
        foreach {signal stage x y} {req req_d clk_fpga_0 rx_clk ack ack_s rx_clk clk_fpga_0} {
            set p mailbox/to_radio/
            set a [dict get $regs ${p}${signal}_reg]
            set b [dict get $regs ${p}${stage}1_reg]; set c [dict get $regs ${p}${stage}2_reg]
            lappend sync $b $c
            lappend rows [list to_radio/$signal/0 $a $b $x $y $limit] [list to_radio/$signal/1 $b $c $y $y [get_property PERIOD [get_clocks $y]]]
        }
        foreach {name clk} {mailbox/axi_run clk_fpga_0 mailbox/radio_run rx_clk mailbox/grant_ok clk_fpga_0 mailbox/release_sync clk_fpga_0} {
            set a [indexed $regs $name 0];set b [indexed $regs $name 1]
            lappend sync $a $b
            lappend rows [list $name/1 $a $b $clk $clk [get_property PERIOD [get_clocks $clk]]]
        }
        check_reset $regs mailbox/ $action
        if {[llength $rows]!=252 || [llength $sync]!=14 || [lsort $async] ne [lsort $sync]} {error "sealed: path count or ASYNC_REG mismatch"}
        set lines [list [join {name source destination launch_clock capture_clock budget_ns delay_ns slack_ns} "\t"]]
        set seen [dict create]
        foreach row $rows {
            lassign $row id a b tx rx budget
            if {[dict exists $seen $b]} {error "sealed: duplicate destination $b"}
            dict set seen $b 1
            if {[clock_of $a] ne $tx || [clock_of $b] ne $rx} {error "sealed: clock mismatch $id"}
            set d [single [get_pins -quiet -of_objects $b -filter {REF_PIN_NAME == D}] "$b/D"]
            if {[string match epoch/* $id]} {
                check_direct $a $d
                set loads [get_pins -quiet -leaf -of_objects [get_nets -quiet -segments -of_objects $d] -filter {DIRECTION == IN}]
                if {[llength $loads]!=1 || [get_property NAME $loads] ne "$b/D"} {error "sealed: epoch fanout $a -> $loads"}
                check_cone [single [get_pins -quiet -of_objects $b -filter {REF_PIN_NAME == CE}] "$b/CE"] {}
            } else {check_direct $a $d}
            lappend lines [join [concat $row [measure $a $b $d $budget $action]] "\t"]
        }
        if {$action eq "apply"} {
            foreach bus $buses {
                lassign $bus launch capture
                set_bus_skew $limit -from $launch -to $capture
            }
        }
        set f [open $filename w];puts $f [join $lines "\n"];close $f
        puts "BR_SEALED_CDC_${action}_PASS paths=252 grounded=243 control=2 sync=7"
    }
}
