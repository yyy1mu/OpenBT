namespace eval br_hop_cdc {
    proc clock_for {cell} {
        set p [get_pins -quiet -of_objects $cell -filter {REF_PIN_NAME == C}]
        set c [get_clocks -quiet -of_objects $p]
        if {[llength $c]!=1} {error "No unique clock at $cell: $c"}
        return $c
    }
    proc expected_driver {x bit start} {
        if {[regexp [format {^%s/held_reg\[%d\](_replica(_[0-9]+)?)?/C$} $x $bit] $start]} {return 1}
        if {$x ne "request_xfer"} {return 0}
        if {$bit==140} {return [regexp {^queued_bank_reg(_replica(_[0-9]+)?)?/C$} $start]}
        if {$bit>=83 && $bit<=110} {
            return [regexp [format {^queued_tag_reg\[%d\](_replica(_[0-9]+)?)?/C$} [expr {$bit-83}]] $start]
        }
        return 0
    }
    proc budget_for {clk} {
        return [expr {min([get_property PERIOD $clk], [expr {[get_property PERIOD $clk] == 10.000000 ? 10.000000 : 4.069010}])}]
    }
    proc validate_design {scope action filename {rf_period 4.069010}} {
        if {$scope ni {board prototype} || $action ni {apply verify}} {error "Invalid CDC use $scope/$action"}
        set prefix {}
        if {$scope eq "board"} {
            set roots [get_cells -quiet -hier -regexp {.*br_connection_0/inst/rf/slots/clocked_kernel[./]hop/request_xfer/req_d1_reg$}]
            if {[llength $roots]!=1} {error "Expected exactly one integrated CDC worker: $roots"}
            set prefix [string range [get_property NAME $roots] 0 end-[string length request_xfer/req_d1_reg]]
        }
        set offset [string length $prefix]
        set regs [dict create]
        foreach c [get_cells -quiet -hier -filter {IS_SEQUENTIAL}] {
            set n [get_property NAME $c]
            if {[string range $n 0 $offset-1] eq $prefix || !$offset} {dict set regs [string range $n $offset end] $c}
        }
        set rf [clock_for [dict get $regs response_xfer/req_d1_reg]]
        set ctrl [clock_for [dict get $regs request_xfer/req_d1_reg]]
        if {$rf eq $ctrl || abs([get_property PERIOD $rf]-$rf_period)>0.001 || abs([get_property PERIOD $ctrl]-10.000000)>0.001} {
            error "Unexpected CDC clocks $rf/$ctrl"
        }
        set expected_paths {}
        foreach {x width sclk dclk tied} [list request_xfer 141 $rf $ctrl {80 81 82 83} response_xfer 37 $ctrl $rf {9}] {
            set ni {};set sources {};set destinations {}
            dict for {n c} $regs {
                if {![regexp [format {^%s/ddata_reg\[([0-9]+)\]$} $x] $n -> bit]} {continue}
                if {$bit >= $width || [clock_for $c] ne $dclk} {error "Unexpected CDC capture $n"}
                set d [get_pins -quiet -of_objects $c -filter {REF_PIN_NAME == D}]
                set drivers [all_fanin -flat -startpoints_only -to $d]
                if {[llength $d]!=1 || [llength $drivers]!=1} {error "non-unique data source $n"}
                set driver_name [get_property NAME $drivers]
                if {$prefix ne {} && [string range $driver_name 0 $offset-1] ne $prefix} {error "External CDC data source $driver_name"}
                if {![expected_driver $x $bit [string range $driver_name $offset end]]} {error "Unexpected source $driver_name for $n"}
                set source [get_cells -of_objects $drivers]
                if {[clock_for $source] ne $sclk} {error "Wrong source clock $source"}
                lappend ni $bit;lappend sources $source;lappend destinations $c
                lappend expected_paths [list $x/$bit $source $c [budget_for $dclk]]
            }
            set missing {}
            for {set i 0} {$i<$width} {incr i} {if {$i ni $ni} {lappend missing $i}}
            if {$scope eq "prototype" && [llength $missing]} {error "$x missing bits $missing"}
            if {$scope eq "board"} {foreach bit $missing {if {$bit ni $tied} {error "$x missing variable bit $bit"}}}
            puts "BR_HOP_BUNDLE $x mapped=[llength $ni] width=$width omitted_tied_bits=$missing"
            if {$action eq "apply"} {set_max_delay -datapath_only [budget_for $dclk] -from $sources -to $destinations}
        }
        foreach {s d a b} [list \
            request_xfer/req_reg request_xfer/req_d1_reg $rf $ctrl \
            request_xfer/ack_reg request_xfer/ack_s1_reg $ctrl $rf \
            response_xfer/req_reg response_xfer/req_d1_reg $ctrl $rf \
            response_xfer/ack_reg response_xfer/ack_s1_reg $rf $ctrl] {
            set sc [dict get $regs $s];set dc [dict get $regs $d]
            if {[clock_for $sc] ne $a || [clock_for $dc] ne $b || ![get_property ASYNC_REG $dc]} {error "Invalid first-stage crossing $sc -> $dc"}
            lappend expected_paths [list $d $sc $dc [budget_for $b]]
            if {$action eq "apply"} {set_max_delay -datapath_only [budget_for $b] -from $sc -to $dc}
        }
        set f [open $filename w]
        puts $f [join {name source destination budget_ns delay_ns slack_ns} "\t"]
        foreach row $expected_paths {
            lassign $row kind src dst budget
            if {$action eq "verify"} {
                set path [get_timing_paths -quiet -from $src -to $dst -delay_type max -max_paths 1]
                if {[llength $path]!=1} {error "Missing audited path: $src to $dst"}
                set delay [get_property DATAPATH_DELAY $path];set slack [get_property SLACK $path]
                if {$delay>=$budget || $slack<0} {error "Crossing violates bound $kind: delay=$delay slack=$slack budget=$budget"}
                lappend row $delay $slack
            }
            puts $f [join $row "\t"]
        }
        close $f
        puts "BR_HOP_CDC_${action}_PASS paths=[llength $expected_paths]"
    }
}
