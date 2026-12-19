set acl_dir [file dirname [file normalize [info script]]]
source $acl_dir/scope.tcl
check_diag_banks before_opt
source $acl_dir/../board-checked/scripts/impl_br_div2_cdc.tcl
source $acl_dir/br_acl_cdc_constraints.tcl
br_acl_cdc::audit board apply br_acl_cdc_plan.tsv

source $acl_dir/br_acl_tx_cdc_constraints.tcl
br_acl_tx_cdc::audit board apply br_acl_tx_cdc_plan.tsv

source $acl_dir/br_sealed_cdc_constraints.tcl
source $acl_dir/hub.tcl
check_shared_reset apply br_hub_cdc_plan.tsv
source $acl_dir/drive.tcl
check_slot_drivers
puts SLOT_DRIVE_apply_PASS
br_sealed_cdc::audit apply br_sealed_cdc_plan.tsv

source $acl_dir/br_scan_cdc_constraints.tcl
br_scan_cdc::audit board apply br_scan_cdc_plan.tsv

source $acl_dir/br_link_budget.tcl

source $acl_dir/probe.tcl
qcheck apply
source $acl_dir/session.tcl
session15::run apply

set ctrl system_i/BOARD_CTRL_AXI_0/inst/ctrl_axi
set config_ram [get_cells $ctrl/cfg/mem_reg]
set flush_ff [get_cells $ctrl/queue_flush_reg]
if {[llength $config_ram]!=1 || [get_property REF_NAME $config_ram] ne "RAMB18E1" || [llength $flush_ff]!=1 || [get_property REF_NAME $flush_ff] ne "FDPE"} {error "unexpected config or flush"}
set_power_opt -exclude_cells $config_ram
set_property DONT_TOUCH true $config_ram
set_property DONT_TOUCH true $flush_ff
puts "PROTECT02_PASS $config_ram $flush_ff"

source $acl_dir/guard_v2.tcl
check_v2_board
check_tx_v2
puts V2_OPT_GATE_PASS
