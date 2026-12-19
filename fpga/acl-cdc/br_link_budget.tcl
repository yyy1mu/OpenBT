namespace eval br_link_budget {
    variable root
    variable bank
    variable regs
    variable indices
    variable cell
    variable path
    variable bit
    variable total
    variable chain
    variable stages
    variable names
    variable stage
    variable n
    set root system_i/BR_RADIO_AXI_0/inst/link_snapshot
    foreach bank {held published} {
        set regs($bank) [get_cells -quiet -hierarchical -filter "IS_SEQUENTIAL && NAME =~ ${root}/${bank}_reg*"]
        set indices($bank) [dict create]
        foreach cell $regs($bank) {
            set path [get_property NAME $cell]
            if {![regexp {_reg\[([0-9]+)\]$} $path -> bit] || $bit>709 || $path ne [format {%s/%s_reg[%d]} $root $bank $bit]} {error "Unexpected snapshot cell $path"}
            if {[dict exists $indices($bank) $bit]} {error "Duplicate snapshot bit $bank:$bit"}
            dict set indices($bank) $bit 1
        }
        for {set bit 0} {$bit<672} {incr bit} {
            if {![dict exists $indices($bank) $bit]} {
                if {$bit<657} {error "Legacy observation missing in $bank: $bit"}
                error "POLL observation missing in $bank: $bit"
            }
        }
        for {set bit 673} {$bit<=704} {incr bit} {
            if {![dict exists $indices($bank) $bit]} {error "History observation missing in $bank: $bit"}
        }
        for {set bit 705} {$bit<=709} {incr bit} {
            if {![dict exists $indices($bank) $bit]} {error "Sequence observation missing in $bank: $bit"}
        }
        set total [dict size $indices($bank)]
        puts "BR_LINK_BUDGET bank=$bank total=$total slot=32 poll=[expr {$total-694}] history=32 seqn=5"
    }
    if {[dict size $indices(held)] != [dict size $indices(published)]} {error "Mismatched snapshot reserved bit"}
    foreach chain {sampled_sync history_sync} {
        set stages [get_cells -quiet -hierarchical -filter "IS_SEQUENTIAL && NAME =~ ${root}/${chain}_reg*"]
        if {[llength $stages]!=2} {error "Invalid $chain chain $stages"}
        set names {}
        foreach stage $stages {
            lappend names [get_property NAME $stage]
            if {![get_property ASYNC_REG $stage]} {error "Missing ASYNC_REG on $stage"}
        }
        foreach n {0 1} {
            if {[format {%s/%s_reg[%d]} $root $chain $n] ni $names} {error "Invalid $chain chain $stages"}
        }
    }
    set_bus_skew 4.069010 -from $regs(held) -to $regs(published)
    puts "BR_LINK_BUDGET_APPLIED skew=4.069010 sync=4"
}
