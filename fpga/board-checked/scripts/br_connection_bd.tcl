proc br_connect_board_port {port pin} {
    set p [get_bd_ports $port]
    set q [get_bd_pins $pin]
    set a [get_bd_nets -quiet -of_objects $p]
    set b [get_bd_nets -quiet -of_objects $q]
    if {[llength $a] && [llength $b]} {
        if {$a ne $b} {error "Conflicting nets at $port ($a) and $pin ($b)"}
    } elseif {[llength $a]} {
        connect_bd_net -net $a $q
    } elseif {[llength $b]} {
        connect_bd_net -net $b $p
    } else {
        connect_bd_net $p $q
    }
}

proc br_check_pin {pin direction width} {
    set p [get_bd_pins $pin]
    set left [get_property LEFT $p]
    set right [get_property RIGHT $p]
    set bits [expr {$left eq "" ? 1 : abs($left - $right) + 1}]
    if {[get_property DIR $p] ne $direction || $bits != $width} {error "Pin mismatch at $pin ($bits bits, [get_property DIR $p])"}
}

proc br_link_ports {} {
    return {page_verified 1 page_fields 77 page_cod 24 packet_tick 64 poll_verified 1 poll_slot_tag 28 poll_channel 7
            sync_updated 1 sync_expired 1 sync_recovered 1 rx_afh_verified 1 page_diag 19 null_diag 8 track_stats 256 arq_stats 96 id1_diag 32 slot_diag 32 poll_diag 16 history_active 1 history_diag 32 sequence_state 5 dm1_live 1 dm1_valid 1 dm1_seqn 1 dm1_data 144 acl_rx_ext 81 tx_dm1_ready 1 tx_dm1_acked 1 tx_dm1_rejected 1 tx_sealed_abort 1 tx_sealed_capable 1 rx_sealed_capable 1 rx_sealed_offer 1 rx_sealed_seqn 1 rx_sealed_retire 1 rx_sealed_commit 1 rx_sealed_abort 1 rx_sealed_failed 1 rx_sealed_ticket 32 rx_sealed_data 176 resume_capable 1 rx_resume_offer 1}
}

proc br_open_connection_bd {root {radio_mode legacy}} {
    if {$radio_mode ni {legacy window}} {error "Unknown board radio mode: $radio_mode"}
    set window [expr {$radio_mode eq "window"}]
    open_project $root/OmniCore-SDR-Firmware.xpr
    set_property IS_ENABLED [expr {!$window}] [get_files -of_objects [get_filesets constrs_1] */hop_fifo.xdc]
    set repos [get_property ip_repo_paths [current_project]]
    set br_repo [file normalize $root/ip_repo/user/BR_RADIO_AXI_1.0]
    if {[lsearch -exact $repos $br_repo]<0} {set_property ip_repo_paths [concat $repos [list $br_repo]] [current_project]}
    update_ip_catalog -rebuild
    open_bd_design [get_files system.bd]
    foreach {cell pin} {
        CH32H417_IP_0 time_discontinuous_out CH32H417_IP_0 iq_transport_idle OC_HOP_ENGINE_AXI_0 br_rf_owned BR_RADIO_AXI_0 page_fields BR_RADIO_AXI_0 iq_transport_idle BR_RADIO_AXI_0 page_diag BR_RADIO_AXI_0 null_diag BR_RADIO_AXI_0 track_stats BR_RADIO_AXI_0 arq_stats BR_RADIO_AXI_0 id1_diag BR_RADIO_AXI_0 slot_diag BR_RADIO_AXI_0 poll_diag BR_RADIO_AXI_0 history_active BR_RADIO_AXI_0 history_diag BR_RADIO_AXI_0 sequence_state BR_RADIO_AXI_0 tx_sealed_meta BR_RADIO_AXI_0 resume_capable BR_RADIO_AXI_0 rx_resume_offer BR_RADIO_AXI_0 tx_resume BR_RADIO_AXI_0 rx_stop_auth BR_RADIO_AXI_0 rx_sealed_data BR_RADIO_AXI_0 dm1_live BR_RADIO_AXI_0 dm1_take BR_RADIO_AXI_0 tx_dm1_valid BR_RADIO_AXI_0 acl_rx_ext BR_RADIO_AXI_0 acl_tx_ext BR_RADIO_AXI_0 page_scan_activity
        BR_RADIO_AXI_0 page_cod BR_RADIO_AXI_0 local_cod BR_RADIO_AXI_0 inquiry_seed BR_RADIO_AXI_0 scan_mode BR_RADIO_AXI_0 inquiry_scan_activity
        axi_ad9361 dac_tx1_mute
    } {
        if {![llength [get_bd_cells -quiet $cell]]} {continue}
        if {![llength [get_bd_pins -quiet $cell/$pin]] || [get_property IS_LOCKED [get_ips system_${cell}_0]]} {
            upgrade_bd_cells [get_bd_cells $cell]
        }
    }
    if {$window && ![llength [get_bd_pins -quiet axi_ad9361/br_sample_strobe]]} {
        upgrade_bd_cells [get_bd_cells axi_ad9361]
    }
    if {[llength [get_bd_cells -quiet BR_RADIO_AXI_0]] == 0} {
        set old_net [get_bd_intf_nets -of_objects [get_bd_intf_pins OC_HOP_ENGINE_AXI_0/S_AXI]]
        set upstream [get_bd_intf_pins -of_objects $old_net -filter {MODE == Master}]
        create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 br_axi_split
        set_property CONFIG.NUM_MI {2} [get_bd_cells br_axi_split]
        set_property CONFIG.NUM_SI {1} [get_bd_cells br_axi_split]
        delete_bd_objs $old_net
        connect_bd_intf_net $upstream [get_bd_intf_pins br_axi_split/S00_AXI]
        connect_bd_intf_net [get_bd_intf_pins br_axi_split/M00_AXI] [get_bd_intf_pins OC_HOP_ENGINE_AXI_0/S_AXI]
        create_bd_cell -type ip -vlnv user.org:user:BR_RADIO_AXI:1.0 BR_RADIO_AXI_0
        connect_bd_intf_net [get_bd_intf_pins br_axi_split/M01_AXI] [get_bd_intf_pins BR_RADIO_AXI_0/s_axi]
        connect_bd_net [get_bd_pins br_axi_split/aclk] [get_bd_pins sys_ps7/FCLK_CLK0]
        connect_bd_net [get_bd_pins br_axi_split/aresetn] [get_bd_pins sys_rstgen/peripheral_aresetn]
        connect_bd_net [get_bd_pins BR_RADIO_AXI_0/s_axi_aclk] [get_bd_pins sys_ps7/FCLK_CLK0]
        connect_bd_net [get_bd_pins BR_RADIO_AXI_0/s_axi_aresetn] [get_bd_pins sys_rstgen/peripheral_aresetn]
        assign_bd_address [get_bd_addr_segs BR_RADIO_AXI_0/s_axi/reg0]
    }
    if {[get_property CONFIG.C_S_AXI_ADDR_WIDTH [get_bd_cells BR_RADIO_AXI_0]] != 12} {
        set_property CONFIG.C_S_AXI_ADDR_WIDTH 12 [get_bd_cells BR_RADIO_AXI_0]
    }
    source $root/scripts/br_route_tx1.tcl
    source $root/scripts/br_route_rx1.tcl
    set_property CONFIG.WINDOW_RADIO $window [get_bd_cells BR_RADIO_AXI_0]
    if {$window} {
        source $root/scripts/br_window_bd.tcl
    } else {
        source $root/scripts/br_route_hop.tcl
    }
    source $root/scripts/br_connection_sources.tcl
    set remove {ochop_hold_xfer.v}
    if {$window} {lappend remove br_profile_bridge.v}
    foreach name $remove {
        set f [get_files -quiet $root/ip_repo/user/OC_HOP_ENGINE_AXI_1.0/hdl/$name]
        if {[llength $f] && [get_property -quiet PARENT_COMPOSITE_FILE $f] eq ""} {remove_files -fileset sources_1 $f}
    }
    set missing {}
    foreach f [br_connection_sources $root 0 $radio_mode] {
        if {![llength [get_files -quiet $f]]} {lappend missing $f}
    }
    if {[llength $missing]} {add_files -norecurse -fileset sources_1 $missing}
    update_compile_order -fileset sources_1
    if {![llength [get_bd_cells -quiet br_connection_0]]} {
        create_bd_cell -type module -reference br_connection_radio br_connection_0
        set_property -dict [list CONFIG.WINDOW_RADIO $window CONFIG.AUTO_PAGE_SCAN 1 CONFIG.HALF_SLOT_SAMPLES 9600 CONFIG.GUARD_SAMPLES 615 CONFIG.TX_TAIL_SAMPLES 64] [get_bd_cells br_connection_0]
        br_route_tx1 br_connection_0
        br_route_rx1 br_connection_0
        connect_bd_net -net [br_net_at sys_ps7/FCLK_CLK0] [get_bd_pins br_connection_0/axi_clk]
        connect_bd_net -net [br_net_at sys_rstgen/peripheral_aresetn] [get_bd_pins br_connection_0/axi_rstn]
        foreach {width pins} {80 afh_map 32 afh_instant 1 {afh_submit afh_mode page_window page_rf_ready sample_gap slot_phase} 5 page_phase 8 local_uap} {
            set c [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 br_zero_$width]
            set_property -dict [list CONFIG.CONST_WIDTH $width CONFIG.CONST_VAL 0] $c
            foreach p $pins { connect_bd_net [get_bd_pins $c/dout] [get_bd_pins br_connection_0/$p] }
        }
        set concat [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 br_local_dac]
        set_property CONFIG.NUM_PORTS 4 $concat
        set n 0
        foreach word {0x4b2b 0xa302 0x7908 0x4f03} {
            set c [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 br_dac_word_$n]
            set_property -dict [list CONFIG.CONST_WIDTH 16 CONFIG.CONST_VAL [expr {$word+0}]] $c
            connect_bd_net [get_bd_pins $c/dout] [get_bd_pins $concat/In$n]
            incr n
        }
        connect_bd_net [get_bd_pins $concat/dout] [get_bd_pins br_connection_0/local_dac]
        if {!$window} {
            br_route_hop br_connection_0 BR_RADIO_AXI_0
            br_connect_pin OC_HOP_ENGINE_AXI_0/br_rf_owned br_connection_0/retune_allowed
        }
    } else {
        update_module_reference [get_ips system_br_connection_0_0]
        set_property CONFIG.WINDOW_RADIO $window [get_bd_cells br_connection_0]
    }
    if {$window} {
        br_route_window br_connection_0 BR_RADIO_AXI_0
        set sample_sink [get_bd_pins br_connection_0/sample_valid]
        set legacy_net [get_bd_nets -quiet -of_objects [get_bd_pins CH32H417_IP_0/sample_strobe_out]]
        if {[llength $legacy_net] && [get_bd_nets -quiet -of_objects $sample_sink] eq $legacy_net} {
            disconnect_bd_net $legacy_net $sample_sink
        }
        br_check_pin axi_ad9361/br_sample_strobe O 1
        br_connect_pin axi_ad9361/br_sample_strobe br_connection_0/sample_valid
    }
    if {![llength [get_bd_pins -quiet br_connection_0/scan_mode]]} {
        update_module_reference [get_bd_cells br_connection_0]
    }
    br_connect_pin BR_RADIO_AXI_0/br_radio_enable br_connection_0/window_profiles_ready
    br_connect_pin CH32H417_IP_0/iq_transport_idle BR_RADIO_AXI_0/iq_transport_idle
    foreach side {rx tx} {br_connect_board_port AD9361_[string toupper $side]_LOCK BR_RADIO_AXI_0/${side}_lock_pin}
    set_property CONFIG.HOP_WORKER_CDC $window [get_bd_cells br_connection_0]
    foreach feature {GRANT_LOOKAHEAD RF_FHS_DEFER TX_PAYLOAD_BANK SPLIT_PAGE_PERMIT CACHE_PREVIEW_BOUNDARY PHASE_WORKER_CDC EARLY_PAGE_TX_STOP TX_FHS_DEFER STAGE_HOP_REQUEST TX_PHASE_COMMIT EARLY_PAGE_RF_STOP CACHE_DAC_EPOCH SPLIT_NULL_DEADLINE TRUST_TX_TIMEKEEPER_TICK PREPARE_NULL_JOB LOCAL_AFH_VALIDATOR AFH_PAIR_LOOKAHEAD} {
        set_property CONFIG.$feature $window [get_bd_cells br_connection_0]
    }
    set_property CONFIG.USE_TIME_DISCONTINUITY 1 [get_bd_cells br_connection_0]
    br_connect_pin CH32H417_IP_0/time_discontinuous_out br_connection_0/time_discontinuous
    foreach {pin width} [br_link_ports] {
        br_connect_pin br_connection_0/$pin BR_RADIO_AXI_0/$pin
    }
    foreach pin {tx_resume rx_stop_auth tx_sealed_meta rx_sealed_epoch rx_verdict_ticket rx_sealed_ready rx_verdict_valid rx_mic_ok dm1_take tx_dm1_valid tx_dm1_data acl_tx_ext page_scan_activity local_cod inquiry_seed scan_mode inquiry_scan_activity} {
        br_connect_pin BR_RADIO_AXI_0/$pin br_connection_0/$pin
    }
    br_connect_pin br_zero_1/dout br_connection_0/tx_dm1_seqn
    br_connect_pin br_connection_0/tx1_mute axi_ad9361/dac_tx1_mute
    validate_bd_design
    br_verify_connection_wiring $radio_mode
    save_bd_design
}

proc br_verify_connection_wiring {{radio_mode legacy}} {
    if {[get_property CONFIG.AUTO_PAGE_SCAN [get_bd_cells br_connection_0]] ne "1"} {error "Autonomous peripheral scan disabled"}
    if {[get_property CONFIG.C_S_AXI_ADDR_WIDTH [get_bd_cells BR_RADIO_AXI_0]] != 12} {error "BR register window must decode all 4096 bytes"}
    foreach {pin width} [br_link_ports] {
        br_check_pin br_connection_0/$pin O $width
        br_check_pin BR_RADIO_AXI_0/$pin I $width
        if {[br_net_at br_connection_0/$pin] ne [br_net_at BR_RADIO_AXI_0/$pin]} {error "Missing BR observation $pin"}
    }
    br_check_pin br_local_dac/dout O 64
    if {[get_property TYPE [get_bd_pins br_connection_0/done_clock]] ne "data"} {
        error "Fastlock completion slot tag must be a data input"
    }
    foreach {n word} {0 0x4b2b 1 0xa302 2 0x7908 3 0x4f03} {
        if {[get_property CONFIG.CONST_VAL [get_bd_cells br_dac_word_$n]] != $word ||
            [br_net_at br_dac_word_$n/dout] ne [br_net_at br_local_dac/In$n]} {error "Wrong local DAC word $n"}
    }
    set axi_mhz [get_property CONFIG.PCW_ACT_FPGA0_PERIPHERAL_FREQMHZ [get_bd_cells sys_ps7]]
    set watchdog [get_property CONFIG.WATCHDOG_CYCLES [get_bd_cells BR_RADIO_AXI_0]]
    if {![string is double -strict $axi_mhz] || ![string is integer -strict $watchdog] || $watchdog != round($axi_mhz*1000000)} {
        error "Task watchdog requires one second at the actual AXI clock ($watchdog cycles, $axi_mhz MHz)"
    }
    set reset_high [get_property CONFIG.C_EXT_RESET_HIGH [get_bd_cells br_radio_reset]]
    if {$reset_high ne "0"} { error "Connected reset input is active-low; IP polarity was $reset_high" }
    foreach {a b} {
        br_connection_0/local_dac br_local_dac/dout
        br_connection_0/adc_i axi_ad9361/adc_data_i0 br_connection_0/adc_q axi_ad9361/adc_data_q0
        br_connection_0/adc_valid_i axi_ad9361/adc_valid_i0 br_connection_0/adc_valid_q axi_ad9361/adc_valid_q0
        br_connection_0/tick_source_ok CH32H417_IP_0/time_valid_out
        br_connection_0/dac_i axi_ad9361/dac_data_i0 br_connection_0/dac_q axi_ad9361/dac_data_q0
        br_connection_0/legacy_i CH32H417_IP_0/dac_data_i0_out br_connection_0/legacy_q CH32H417_IP_0/dac_data_q0_out
        CH32H417_IP_0/dac_data_i1_out axi_ad9361/dac_data_i1 CH32H417_IP_0/dac_data_q1_out axi_ad9361/dac_data_q1
        br_connection_0/radio_rstn br_radio_reset/peripheral_aresetn br_connection_0/radio_clk axi_ad9361/l_clk
        br_connection_0/sample_tick CH32H417_IP_0/time_now_out
    } { if {[br_net_at $a] ne [br_net_at $b]} { error "Missing connection $a to $b" } }
    set sample_source [expr {$radio_mode eq "window" ? "axi_ad9361/br_sample_strobe" : "CH32H417_IP_0/sample_strobe_out"}]
    if {[br_net_at br_connection_0/sample_valid] ne [br_net_at $sample_source]} {error "Missing sample request from $sample_source"}
    foreach {from to width} {
        CH32H417_IP_0/time_discontinuous_out br_connection_0/time_discontinuous 1
        br_connection_0/tx1_mute axi_ad9361/dac_tx1_mute 1
        axi_ad9361/l_clk axi_ad9361/clk 1
        BR_RADIO_AXI_0/tx_resume br_connection_0/tx_resume 1
        BR_RADIO_AXI_0/rx_stop_auth br_connection_0/rx_stop_auth 2
        BR_RADIO_AXI_0/tx_sealed_meta br_connection_0/tx_sealed_meta 5
        BR_RADIO_AXI_0/rx_sealed_epoch br_connection_0/rx_sealed_epoch 32
        BR_RADIO_AXI_0/rx_verdict_ticket br_connection_0/rx_verdict_ticket 32
        BR_RADIO_AXI_0/rx_sealed_ready br_connection_0/rx_sealed_ready 1
        BR_RADIO_AXI_0/rx_verdict_valid br_connection_0/rx_verdict_valid 1
        BR_RADIO_AXI_0/rx_mic_ok br_connection_0/rx_mic_ok 1
        BR_RADIO_AXI_0/dm1_take br_connection_0/dm1_take 1
        BR_RADIO_AXI_0/tx_dm1_valid br_connection_0/tx_dm1_valid 1
        BR_RADIO_AXI_0/tx_dm1_data br_connection_0/tx_dm1_data 144
        BR_RADIO_AXI_0/acl_tx_ext br_connection_0/acl_tx_ext 81
        BR_RADIO_AXI_0/page_scan_activity br_connection_0/page_scan_activity 32
        BR_RADIO_AXI_0/local_cod br_connection_0/local_cod 24
        BR_RADIO_AXI_0/inquiry_seed br_connection_0/inquiry_seed 16
        BR_RADIO_AXI_0/scan_mode br_connection_0/scan_mode 2
        BR_RADIO_AXI_0/inquiry_scan_activity br_connection_0/inquiry_scan_activity 32
        br_zero_1/dout br_connection_0/tx_dm1_seqn 1
        BR_RADIO_AXI_0/br_mode br_connection_0/br_mode 1
        BR_RADIO_AXI_0/br_radio_enable br_connection_0/enable 1
        axi_ad9361/l_clk BR_RADIO_AXI_0/radio_clk 1
        br_radio_reset/peripheral_aresetn BR_RADIO_AXI_0/radio_rstn 1
        sys_ps7/FCLK_CLK0 BR_RADIO_AXI_0/s_axi_aclk 1
        sys_ps7/FCLK_CLK0 CH32H417_IP_0/s00_axi_aclk 1
        sys_ps7/FCLK_CLK0 br_connection_0/axi_clk 1
        sys_rstgen/peripheral_aresetn BR_RADIO_AXI_0/s_axi_aresetn 1
    } {
        br_check_pin $from O $width
        br_check_pin $to I $width
        if {[br_net_at $from] ne [br_net_at $to]} {error "Missing connection from $from to $to"}
    }
    set hop_xdc [get_files -of_objects [get_filesets constrs_1] */hop_fifo.xdc]
    if {bool([get_property IS_ENABLED $hop_xdc]) != ($radio_mode eq "legacy")} {error "Incorrect HOP FIFO constraint selection"}
    if {$radio_mode eq "window"} {br_verify_window_wiring} else {br_verify_hop_wiring}
    foreach {property expected} {HALF_SLOT_SAMPLES 9600 GUARD_SAMPLES 615 TX_TAIL_SAMPLES 64 EXTERNAL_AFH_CONTROL 0 USE_TIME_DISCONTINUITY 1} {
        if {[get_property CONFIG.$property [get_bd_cells br_connection_0]] != $expected} {error "Unexpected BR parameter $property"}
    }
    foreach {width sinks} {80 afh_map 32 afh_instant 1 {afh_submit afh_mode page_window page_rf_ready sample_gap slot_phase} 5 page_phase 8 local_uap} {
        set c br_zero_$width
        if {[get_property CONFIG.CONST_VAL [get_bd_cells $c]] != 0} {error "Nonzero BR constant $c"}
        foreach pin $sinks {if {[br_net_at br_connection_0/$pin] ne [br_net_at $c/dout]} {error "Wrong source for BR input $pin"}}
    }
}

proc br_verify_hop_wiring {} {
    set hop OC_HOP_ENGINE_AXI_0
    if {[get_property -quiet CONFIG.ENABLE_BR_LOADER [get_bd_cells $hop]] ne "1"} {
        error "The board HOP instance must enable the Bluetooth channel loader"
    }
    foreach {from to width} {
        br_connection_0/br_valid OC_HOP_ENGINE_AXI_0/br_valid 1
        br_connection_0/br_ack OC_HOP_ENGINE_AXI_0/br_ack 1
        br_connection_0/br_slot_tag OC_HOP_ENGINE_AXI_0/br_clock 28
        br_connection_0/br_channel OC_HOP_ENGINE_AXI_0/br_channel 7
        br_connection_0/br_slot OC_HOP_ENGINE_AXI_0/br_slot 3
        br_connection_0/br_active_slot OC_HOP_ENGINE_AXI_0/br_active_slot 3
        OC_HOP_ENGINE_AXI_0/br_ready br_connection_0/br_ready 1
        OC_HOP_ENGINE_AXI_0/br_done br_connection_0/br_done 1
        OC_HOP_ENGINE_AXI_0/br_abort br_connection_0/loader_abort 1
        OC_HOP_ENGINE_AXI_0/br_done_clock br_connection_0/done_clock 28
        OC_HOP_ENGINE_AXI_0/br_done_channel br_connection_0/done_channel 7
        OC_HOP_ENGINE_AXI_0/br_done_slot br_connection_0/done_slot 3
        OC_HOP_ENGINE_AXI_0/ad9361_ctrl_in br_connection_0/legacy_ctrl_in 4
        CH32H417_IP_0/iq_transport_idle OC_HOP_ENGINE_AXI_0/br_transport_idle 1
        OC_HOP_ENGINE_AXI_0/br_rf_owned br_connection_0/retune_allowed 1
        OC_HOP_ENGINE_AXI_0/br_rf_owned br_connection_0/rf_owned 1
        BR_RADIO_AXI_0/br_mode OC_HOP_ENGINE_AXI_0/br_mode 1
        axi_ad9361/l_clk OC_HOP_ENGINE_AXI_0/radio_clk 1
        sys_ps7/FCLK_CLK0 OC_HOP_ENGINE_AXI_0/s_axi_aclk 1
    } {
        br_check_pin $from O $width
        br_check_pin $to I $width
        if {[br_net_at $from] ne [br_net_at $to]} {error "Missing HOP connection from $from to $to"}
    }
    foreach {port pin} {
        AD9361_CTRL_IN br_connection_0/ctrl_in
        AD9361_RX_LOCK br_connection_0/rx_lock_pin AD9361_RX_LOCK OC_HOP_ENGINE_AXI_0/ad9361_rx_lock
        AD9361_TX_LOCK br_connection_0/tx_lock_pin AD9361_TX_LOCK OC_HOP_ENGINE_AXI_0/ad9361_tx_lock
        spi0_csn_0_o OC_HOP_ENGINE_AXI_0/ad9361_spi_csn spi0_clk_o OC_HOP_ENGINE_AXI_0/ad9361_spi_sclk
        spi0_sdo_o OC_HOP_ENGINE_AXI_0/ad9361_spi_sdo spi0_sdi_i OC_HOP_ENGINE_AXI_0/ad9361_spi_sdi
    } {
        if {[br_net_at $pin] ne [get_bd_nets -of_objects [get_bd_ports $port]]} {error "Missing board connection $port to $pin"}
    }
    if {[br_net_at br_connection_0/legacy_ctrl_in] eq [br_net_at br_connection_0/ctrl_in]} {error "CTRL_IN mux was bypassed"}
}

proc br_check_connection_wrapper {{radio_mode legacy} {check_handoff 1}} {
    set bd [get_files system.bd]
    if {$radio_mode eq "legacy"} {
        set instance system_OC_HOP_ENGINE_AXI_0_0
        set wrapper [file join [file dirname $bd] ip $instance synth $instance.v]
        set f [open $wrapper r]
        set verilog [read $f]
        close $f
        if {![regexp {\.ENABLE_BR_LOADER\s*\(\s*1\s*\)} $verilog]} {error "Loader disabled in synthesis wrapper $wrapper"}
        foreach pin {br_transport_idle br_rf_owned} {
            if {![regexp [format {\.%s\s*\(\s*%s\s*\)} $pin $pin] $verilog]} {error "Missing $pin in HOP synthesis wrapper"}
        }
    }
    set adi_instance system_axi_ad9361_0
    set adi_wrapper [file join [file dirname $bd] ip $adi_instance synth $adi_instance.v]
    set f [open $adi_wrapper r]
    set verilog [read $f]
    close $f
    if {![regexp {\.dac_tx1_mute\s*\(\s*dac_tx1_mute\s*\)} $verilog]} {error "TX1 mute missing in $adi_wrapper"}
    if {$radio_mode eq "window" && ![regexp {\.br_sample_strobe\s*\(\s*br_sample_strobe\s*\)} $verilog]} {
        error "Registered ADC sample strobe missing in $adi_wrapper"
    }
    set sources [get_files -compile_order sources -used_in synthesis -of_objects [get_filesets sources_1]]
    set control system_BR_RADIO_AXI_0_0
    set f [open [file join [file dirname $bd] ip $control synth $control.v] r]
    set verilog [read $f]
    close $f
    if {![regexp {\.C_S_AXI_ADDR_WIDTH\s*\(\s*12\s*\)} $verilog]} {error "BR control address width lost in synthesis wrapper"}
    foreach {pin width} [br_link_ports] {
        if {![regexp [format {\.%s\s*\(\s*%s\s*\)} $pin $pin] $verilog]} {error "Missing observation $pin in $control"}
    }
    set legacy [expr {$radio_mode eq "legacy"}]
    foreach {name count} [list ochop_hold_xfer.v $legacy br_profile_bridge.v $legacy br_link_snapshot.v 1 br_tracking_counters.v 1 br_id1_observer.v 1 br_slot_observer.v 1 br_slot_history.v 1 br_first_poll_observer.v 1 br_fhs_tx.v 1 br_inquiry_backoff.v 1 br_inquiry_channels.v 1 br_inquiry_clock.v 1 br_inquiry_id.v 1 br_inquiry_response.v 1 br_inquiry_tuner.v 1 br_inquiry_tx.v 1 br_inquiry_window.v 1 br_scan_arbiter.v 1 br_dm1_queue.v 0 br_dh1_rx.v 1 br_acl_queue.v 1 br_acl_cdc.v 1 br_acl_tx_cdc.v 1 br_dm1_cdc.v 1 br_dm1_tx_cdc.v 1 br_dm1_rx_arq.v 1 br_dm1_tx_arq.v 0 br_acl_tx_arq.v 1 br_reply_tx.v 1 oc_hold_xfer.v 1 br_hop_worker_cdc.v [expr {!$legacy}] br_phase_worker_cdc.v [expr {!$legacy}]] {
        set instances [lsearch -all -inline -glob $sources */$name]
        if {[llength $instances] != $count} {error "Expected $count synthesis source(s) for $name, found $instances"}
    }
    if {!$legacy} {
        foreach pin {rx_lock_pin tx_lock_pin iq_transport_idle br_radio_enable local_cod inquiry_seed scan_mode inquiry_scan_activity} {
            if {![regexp [format {\.%s\s*\(\s*%s\s*\)} $pin $pin] $verilog]} {error "Missing window control pin $pin in $control"}
        }
        if {![regexp {\.WINDOW_RADIO\s*\(\s*1\s*\)} $verilog]} {error "Window mode missing in $control"}
        set instance system_br_connection_0_0
        set f [open [file join [file dirname $bd] ip $instance synth $instance.v] r]
        set radio [read $f]
        close $f
        foreach {param value} {WINDOW_RADIO 1 AUTO_PAGE_SCAN 1 USE_TIME_DISCONTINUITY 1 HOP_WORKER_CDC 1 HALF_SLOT_SAMPLES 9600 GUARD_SAMPLES 615 TX_TAIL_SAMPLES 64 GRANT_LOOKAHEAD 1 RF_FHS_DEFER 1 TX_PAYLOAD_BANK 1 SPLIT_PAGE_PERMIT 1 CACHE_PREVIEW_BOUNDARY 1 PHASE_WORKER_CDC 1 EARLY_PAGE_TX_STOP 1 TX_FHS_DEFER 1 STAGE_HOP_REQUEST 1 TX_PHASE_COMMIT 1 EARLY_PAGE_RF_STOP 1 CACHE_DAC_EPOCH 1 SPLIT_NULL_DEADLINE 1 TRUST_TX_TIMEKEEPER_TICK 1 PREPARE_NULL_JOB 1 LOCAL_AFH_VALIDATOR 1 AFH_PAIR_LOOKAHEAD 1} {
            if {![regexp [format {\.%s\s*\(\s*%d\s*\)} $param $value] $radio]} {error "Unexpected $param in $instance synthesis wrapper"}
        }
        set root [get_property DIRECTORY [current_project]]
        if {$check_handoff} {
            puts [exec python3 $root/scripts/check_br_window_handoff.py [file join [file dirname $bd] hw_handoff system.hwh]]
        }
    }
}

proc br_check_loader_wrapper {} {br_check_connection_wrapper legacy}
