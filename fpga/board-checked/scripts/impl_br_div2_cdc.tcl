set here [file dirname [file normalize [info script]]]
source $here/br_hop_cdc_constraints.tcl
source $here/br_phase_cdc_constraints.tcl
br_hop_cdc::validate_design board apply br_hop_cdc_plan.tsv 16.000000
br_phase_cdc::audit apply br_phase_cdc_plan.tsv board 16.000000
