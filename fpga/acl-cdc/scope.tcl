proc check_diag_banks {phase} {
    set root system_i/CH32H417_IP_0/inst/CH32H417_IP_v1_0_S00_AXI_inst
    if {[llength [get_cells -quiet -hierarchical -filter {NAME =~ *CH32H417_Fsm*}]]} {error "legacy CH32 stream logic present"}
    if {[llength [get_cells -quiet -hierarchical -filter {REF_NAME == br_task_guard}]] != 1} {error "unexpected guard count"}
    foreach {bank width} {held_ticks 64 snapshot 64 req_sync 2 ack_sync 2 valid_sync 2 radio_release 3} {
        set regs [get_cells -quiet -hierarchical -filter "NAME =~ $root/${bank}_reg* && IS_SEQUENTIAL"]
        if {[llength $regs]!=$width} {error "bad register count $bank [llength $regs]"}
        set names {}
        foreach reg $regs {
            lappend names [get_property NAME $reg]
            if {$width<64 && ![get_property ASYNC_REG $reg]} {error "missing ASYNC_REG $reg"}
        }
        for {set n 0} {$n<$width} {incr n} {
            if {[format {%s/%s_reg[%d]} $root $bank $n] ni $names} {error "missing $bank bit $n"}
        }
    }
    puts "OBC_CLOCK_SCOPE_PASS $phase snapshot=64+64 sync=9 guard=1"
}
