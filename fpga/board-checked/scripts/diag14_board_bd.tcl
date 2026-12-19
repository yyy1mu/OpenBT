proc br_r1t1_replace_sink {source sink} {
    set from [get_bd_pins $source]
    set to [get_bd_pins $sink]
    set previous [get_bd_nets -quiet -of_objects $to]
    if {[llength $previous] && $previous eq [get_bd_nets -quiet -of_objects $from]} {return}
    if {[llength $previous]} {disconnect_bd_net $previous $to}
    br_connect_pin $source $sink
}

proc br_r1t1_sources {root} {
    set files {}
    foreach name {br_r1t1_sample_align br_r1t1_board_io} {
        lappend files [file join $root ip_repo user BR_RADIO_AXI_1.0 hdl $name.v]
    }
    return $files
}

proc br_r1t1_patch_bd {root} {
    set adi axi_ad9361
    set radio br_connection_0
    set ctl BR_RADIO_AXI_0
    set io br_r1t1_io
    if {![llength [get_bd_pins -quiet $adi/dac_tx1_loopback_inhibit]]} {
        upgrade_bd_cells [get_bd_cells $adi]
    }
    foreach port {l_clk adc_r1_mode dac_r1_mode br_sample_strobe} {br_check_pin $adi/$port O 1}
    br_check_pin $adi/dac_tx1_loopback_inhibit I 1
    set_property CONFIG.BR_SPLIT_RX_LOOPBACK 1 [get_bd_cells $adi]
    foreach f [br_r1t1_sources $root] {
        if {![llength [get_files -quiet $f]]} {add_files -norecurse -fileset sources_1 $f}
    }
    update_compile_order -fileset sources_1
    if {![llength [get_bd_cells -quiet $io]]} {create_bd_cell -type module -reference br_r1t1_board_io $io}
    if {![llength [get_bd_cells -quiet br_legacy_zero]]} {
        create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 br_legacy_zero
        set_property -dict {CONFIG.CONST_WIDTH 16 CONFIG.CONST_VAL 0} [get_bd_cells br_legacy_zero]
    }
    set_property -dict {CONFIG.ALIGN_DIAG 1 CONFIG.NULL_DIAG_BUILD 638718472 CONFIG.ARQ_DIAG 1 CONFIG.ID1_DIAG 1 CONFIG.SLOT_DIAG 1 CONFIG.POLL_DIAG 1 CONFIG.HISTORY_DIAG 1 CONFIG.SEQN_DIAG 1 CONFIG.SEALED_DM1_TX 1 CONFIG.SEALED_DM1_RX 1 CONFIG.STOP_VERDICT 1 CONFIG.RESUME_RX 1 CONFIG.RESUME_TX 1} [get_bd_cells $ctl]
    set_property -dict {CONFIG.RADIO_CADENCE 2 CONFIG.TX_PIPE_SAMPLES 3 CONFIG.RX_BANK 1 CONFIG.CONFIGURABLE_SCAN 1 CONFIG.DUAL_SCAN 1 CONFIG.MIXED_ACL 1 CONFIG.DM1_QUEUE 1 CONFIG.DM1_TX 1 CONFIG.DM1_RX_ARQ 1 CONFIG.DM1_TX_ARQ 1 CONFIG.SEALED_DM1_TX 1 CONFIG.SEALED_DM1_RX 1 CONFIG.STOP_VERDICT 1 CONFIG.RESUME_RX 1 CONFIG.RESUME_TX 1} [get_bd_cells $radio]
    foreach {from to} [list \
        $adi/l_clk $io/radio_clk \
        br_radio_reset/peripheral_aresetn $io/board_rstn sys_rstgen/peripheral_aresetn $io/axi_rstn \
        $ctl/br_radio_enable $io/br_owned $io/align_diag $ctl/align_diag \
        $adi/br_sample_strobe $io/raw_strobe $adi/adc_r1_mode $io/adc_r1_mode $adi/dac_r1_mode $io/dac_r1_mode \
        $adi/dac_valid_i0 $io/dac_valid_i $adi/dac_valid_q0 $io/dac_valid_q \
        $adi/adc_valid_i0 $io/raw_i_valid $adi/adc_valid_q0 $io/raw_q_valid \
        $adi/adc_data_i0 $io/raw_i $adi/adc_data_q0 $io/raw_q \
        CH32H417_IP_0/time_now_out $io/raw_tick CH32H417_IP_0/time_valid_out $io/time_valid \
        CH32H417_IP_0/time_discontinuous_out $io/raw_jump \
        $adi/dac_enable_i0 $io/dac_enable_i $adi/dac_enable_q0 $io/dac_enable_q \
        CH32H417_IP_0/dac_data_i0_out $io/legacy_i CH32H417_IP_0/dac_data_q0_out $io/legacy_q \
        $radio/dac_i $io/br_tx_i $radio/dac_q $io/br_tx_q $radio/tx1_mute $io/br_mute \
        $io/fast_dac_i $adi/dac_data_i0 $io/fast_dac_q $adi/dac_data_q0 $io/dac_mute $adi/dac_tx1_mute $io/loopback_inhibit $adi/dac_tx1_loopback_inhibit \
        $io/radio_sample $radio/sample_valid $io/radio_sample $radio/adc_valid_i $io/radio_sample $radio/adc_valid_q \
        $io/radio_sample $radio/dac_valid_i $io/radio_sample $radio/dac_valid_q \
        $io/radio_tick $radio/sample_tick $io/radio_adc_i $radio/adc_i $io/radio_adc_q $radio/adc_q \
        $io/radio_src_ok $radio/tick_source_ok $io/radio_gap $radio/sample_gap $io/radio_jump $radio/time_discontinuous \
        $io/radio_dac_arm $radio/dac_enable_i $io/radio_dac_arm $radio/dac_enable_q \
        br_legacy_zero/dout $radio/legacy_i br_legacy_zero/dout $radio/legacy_q] {
        br_r1t1_replace_sink $from $to
        if {[br_net_at $from] ne [br_net_at $to]} {error "BR 1R1T rewiring failed at $from -> $to"}
    }
    foreach dst [list $io/radio_clk $radio/radio_clk $ctl/radio_clk br_radio_reset/slowest_sync_clk] {
        if {[br_net_at $adi/l_clk] ne [br_net_at $dst]} {error "BR 1R1T uses an unexpected clock at $dst"}
    }
    br_verify_window_wiring
    validate_bd_design
    save_bd_design
}

proc br_r1t1_open_bd {root} {
    source $root/scripts/br_connection_bd.tcl
    br_open_connection_bd $root window
    br_r1t1_patch_bd $root
}

proc br_r1t1_check_wrappers {root} {
    set bd [get_files system.bd]
    br_check_connection_wrapper window 0
    foreach {instance names} {system_axi_ad9361_0 {l_clk br_sample_strobe adc_r1_mode dac_r1_mode dac_tx1_mute dac_tx1_loopback_inhibit}
                              system_br_r1t1_io_0 {radio_clk axi_rstn raw_tick adc_r1_mode dac_r1_mode dac_valid_i dac_valid_q dac_mute loopback_inhibit}} {
        set f [open [file join [file dirname $bd] ip $instance synth $instance.v] r]
        set text [read $f]
        close $f
        foreach pin $names {
            if {![regexp [format {\.%s\s*\(\s*%s\s*\)} $pin $pin] $text]} {error "Missing $pin in $instance synthesis wrapper"}
        }
    }
    set f [open [file join [file dirname $bd] ip system_br_connection_0_0 synth system_br_connection_0_0.v] r]
    set radio [read $f]
    close $f
    if {![regexp {\.null_diag\s*\(\s*null_diag\s*\)} $radio]} {error "Missing NULL observation in radio wrapper"}
    if {![regexp {\.track_stats\s*\(\s*track_stats\s*\)} $radio]} {error "Missing tracking counters in radio wrapper"}
    foreach pin {page_scan_activity page_cod local_cod inquiry_seed scan_mode inquiry_scan_activity} {
        if {![regexp [format {\.%s\s*\(\s*%s\s*\)} $pin $pin] $radio]} {error "Missing $pin in radio wrapper"}
    }
    foreach {param value} {CONFIGURABLE_SCAN 1 DUAL_SCAN 1 RADIO_CADENCE 2 TX_PIPE_SAMPLES 3 RX_BANK 1 PREPARE_NULL_JOB 1 MIXED_ACL 1 DM1_QUEUE 1 DM1_TX 1 DM1_TX_ARQ 1 DM1_RX_ARQ 1 SEALED_DM1_TX 1 SEALED_DM1_RX 1 STOP_VERDICT 1 RESUME_RX 1 RESUME_TX 1} {
        if {![regexp [format {\.%s\s*\(\s*%d\s*\)} $param $value] $radio]} {error "Wrong $param in BR 1R1T wrapper"}
    }
    set compile [get_files -compile_order sources -used_in synthesis -of_objects [get_filesets sources_1]]
    foreach f [br_r1t1_sources $root] {
        if {[llength [lsearch -all -inline -glob $compile */[file tail $f]]]!=1} {error "Expected exactly one synthesis source $f"}
    }
    puts [exec python3 $root/scripts/check_diag14_handoff.py [file join [file dirname $bd] hw_handoff system.hwh]]
}
