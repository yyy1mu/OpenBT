namespace eval br_phase_cdc {
    proc find_anchor {scope} {
        switch -- $scope {
            ooc {set prefix {}}
            board {set prefix {system_i/br_connection_0/inst/}}
            default {error "Invalid phase CDC scope: $scope"}
        }
        set pattern [format {^%srf/slots/clock_anchor/geometry_worker[./]worker/request_xfer/req_d1_reg$} $prefix]
        set anchor [get_cells -quiet -hier -regexp $pattern]
        if {[llength $anchor]!=1} {error "Expected one phase worker in scope $scope: $anchor"}
        return $anchor
    }
    proc audit {action filename {scope ooc} {rf_period 4.069010}} {
        if {$action ni {apply verify}} {error "Invalid phase CDC audit action $action"}
        set anchor [find_anchor $scope]
        set begin [string range [get_property NAME $anchor] 0 end-[string length request_xfer/req_d1_reg]]
        set n [string length $begin];set regs [dict create]
        foreach cell [get_cells -quiet -hier -filter {IS_SEQUENTIAL}] {
            set path [get_property NAME $cell]
            if {[string range $path 0 $n-1] eq $begin} {dict set regs [string range $path $n end] $cell}
        }
        set rf [br_hop_cdc::clock_for [dict get $regs response_xfer/req_d1_reg]]
        set ctrl [br_hop_cdc::clock_for [dict get $regs request_xfer/req_d1_reg]]
        if {$rf eq $ctrl || abs([get_property PERIOD $rf]-$rf_period)>0.001 || abs([get_property PERIOD $ctrl]-10.000000)>0.001} {
            error "Unexpected phase worker clocks $rf/$ctrl"
        }
        set records {}
        foreach {link width source_clk dest_clk} [list request_xfer 129 $rf $ctrl response_xfer 30 $ctrl $rf] {
            set seen {};set sources {};set destinations {}
            dict for {path cell} $regs {
                if {![regexp [format {^%s/ddata_reg\[([0-9]+)\]$} $link] $path -> bit]} {continue}
                if {$bit >= $width || [br_hop_cdc::clock_for $cell] ne $dest_clk} {error "Invalid matching capture $path"}
                set pin [get_pins -quiet -of_objects $cell -filter {REF_PIN_NAME == D}]
                set src_pin [all_fanin -flat -startpoints_only -to $pin]
                if {[llength $pin]!=1 || [llength $src_pin]!=1} {error "Non-unique phase bundle driver for $path"}
                set full [get_property NAME $src_pin];set short [string range $full $n end]
                if {[string range $full 0 $n-1] ne $begin} {error "External driver $full for $path"}
                set permitted [list $bit]
                if {$link eq "response_xfer" && $bit>=24 && $bit<=28} {set permitted {24 25 26 27 28}}
                set driver_bit -1
                if {![regexp [format {^%s/held_reg\[([0-9]+)\](_replica(_[0-9]+)?)?/C$} $link] $short -> driver_bit] &&
                    !($link eq "request_xfer" && [regexp {^await_key_reg\[([0-9]+)\](_replica(_[0-9]+)?)?/C$} $short -> driver_bit])} {
                    error "Invalid phase bundle driver $short for $path"
                }
                if {$driver_bit ni $permitted} {error "Mismatched phase bundle bit $short -> $path"}
                set src [get_cells -of_objects $src_pin]
                if {[br_hop_cdc::clock_for $src] ne $source_clk} {error "Wrong launch clock for $src"}
                lappend seen $bit;lappend sources $src;lappend destinations $cell
                lappend records [list $link/$bit $src $cell [br_hop_cdc::budget_for $dest_clk]]
            }
            set missing {};set sign_count 0
            for {set k 0} {$k<$width} {incr k} {
                if {$k in $seen && $k>=24 && $k<=28} {incr sign_count}
                if {$k ni $seen} {lappend missing $k}
            }
            foreach k $missing {
                if {$link ne "response_xfer" || $k<24 || $k>28 || !$sign_count} {error "Missing non-redundant phase bit $link/$k"}
            }
            puts "BR_PHASE_CDC_BUNDLE $link width=$width mapped=[llength $seen] sign_aliases=$missing"
            if {$action eq "apply"} {set_max_delay -datapath_only [br_hop_cdc::budget_for $dest_clk] -from $sources -to $destinations}
        }
        foreach {launch capture src_clk dst_clk} [list \
            request_xfer/req_reg request_xfer/req_d1_reg $rf $ctrl \
            request_xfer/ack_reg request_xfer/ack_s1_reg $ctrl $rf \
            response_xfer/req_reg response_xfer/req_d1_reg $ctrl $rf \
            response_xfer/ack_reg response_xfer/ack_s1_reg $rf $ctrl] {
            set src [dict get $regs $launch];set dst [dict get $regs $capture]
            if {![get_property ASYNC_REG $dst] || [br_hop_cdc::clock_for $src] ne $src_clk || [br_hop_cdc::clock_for $dst] ne $dst_clk} {
                error "Invalid first-stage phase CDC $src -> $dst"
            }
            lappend records [list $capture $src $dst [br_hop_cdc::budget_for $dst_clk]]
            if {$action eq "apply"} {set_max_delay -datapath_only [br_hop_cdc::budget_for $dst_clk] -from $src -to $dst}
        }
        set fd [open $filename w];puts $fd [join {name source destination budget_ns delay_ns slack_ns} "\t"]
        foreach row $records {
            lassign $row tag src dst bound
            if {$action eq "verify"} {
                set path [get_timing_paths -quiet -from $src -to $dst -delay_type max -max_paths 1]
                if {[llength $path]!=1} {error "No timed phase path $tag"}
                set delay [get_property DATAPATH_DELAY $path];set slack [get_property SLACK $path]
                if {$delay >= $bound || $slack<0} {error "Phase CDC delay $tag: $delay/$bound slack=$slack"}
                lappend row $delay $slack
            }
            puts $fd [join $row "\t"]
        }
        close $fd
        puts "BR_PHASE_CDC_${action}_PASS paths=[llength $records]"
    }
}
