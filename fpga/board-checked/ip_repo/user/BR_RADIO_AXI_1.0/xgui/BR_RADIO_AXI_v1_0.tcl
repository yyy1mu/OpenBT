# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "ALIGN_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "ARQ_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "C_S_AXI_ADDR_WIDTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "C_S_AXI_DATA_WIDTH" -parent ${Page_0}
  ipgui::add_param $IPINST -name "HISTORY_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "ID1_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "NULL_DIAG_BUILD" -parent ${Page_0}
  ipgui::add_param $IPINST -name "POLL_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "RESUME_RX" -parent ${Page_0}
  ipgui::add_param $IPINST -name "RESUME_TX" -parent ${Page_0}
  ipgui::add_param $IPINST -name "SEALED_DM1_RX" -parent ${Page_0}
  ipgui::add_param $IPINST -name "SEALED_DM1_TX" -parent ${Page_0}
  ipgui::add_param $IPINST -name "SEQN_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "SLOT_DIAG" -parent ${Page_0}
  ipgui::add_param $IPINST -name "STOP_VERDICT" -parent ${Page_0}
  ipgui::add_param $IPINST -name "WATCHDOG_CYCLES" -parent ${Page_0}
  ipgui::add_param $IPINST -name "WINDOW_RADIO" -parent ${Page_0}


}

proc update_PARAM_VALUE.ALIGN_DIAG { PARAM_VALUE.ALIGN_DIAG } {
	# Procedure called to update ALIGN_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ALIGN_DIAG { PARAM_VALUE.ALIGN_DIAG } {
	# Procedure called to validate ALIGN_DIAG
	return true
}

proc update_PARAM_VALUE.ARQ_DIAG { PARAM_VALUE.ARQ_DIAG } {
	# Procedure called to update ARQ_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ARQ_DIAG { PARAM_VALUE.ARQ_DIAG } {
	# Procedure called to validate ARQ_DIAG
	return true
}

proc update_PARAM_VALUE.C_S_AXI_ADDR_WIDTH { PARAM_VALUE.C_S_AXI_ADDR_WIDTH } {
	# Procedure called to update C_S_AXI_ADDR_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_ADDR_WIDTH { PARAM_VALUE.C_S_AXI_ADDR_WIDTH } {
	# Procedure called to validate C_S_AXI_ADDR_WIDTH
	return true
}

proc update_PARAM_VALUE.C_S_AXI_DATA_WIDTH { PARAM_VALUE.C_S_AXI_DATA_WIDTH } {
	# Procedure called to update C_S_AXI_DATA_WIDTH when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.C_S_AXI_DATA_WIDTH { PARAM_VALUE.C_S_AXI_DATA_WIDTH } {
	# Procedure called to validate C_S_AXI_DATA_WIDTH
	return true
}

proc update_PARAM_VALUE.HISTORY_DIAG { PARAM_VALUE.HISTORY_DIAG } {
	# Procedure called to update HISTORY_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.HISTORY_DIAG { PARAM_VALUE.HISTORY_DIAG } {
	# Procedure called to validate HISTORY_DIAG
	return true
}

proc update_PARAM_VALUE.ID1_DIAG { PARAM_VALUE.ID1_DIAG } {
	# Procedure called to update ID1_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.ID1_DIAG { PARAM_VALUE.ID1_DIAG } {
	# Procedure called to validate ID1_DIAG
	return true
}

proc update_PARAM_VALUE.NULL_DIAG_BUILD { PARAM_VALUE.NULL_DIAG_BUILD } {
	# Procedure called to update NULL_DIAG_BUILD when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.NULL_DIAG_BUILD { PARAM_VALUE.NULL_DIAG_BUILD } {
	# Procedure called to validate NULL_DIAG_BUILD
	return true
}

proc update_PARAM_VALUE.POLL_DIAG { PARAM_VALUE.POLL_DIAG } {
	# Procedure called to update POLL_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.POLL_DIAG { PARAM_VALUE.POLL_DIAG } {
	# Procedure called to validate POLL_DIAG
	return true
}

proc update_PARAM_VALUE.RESUME_RX { PARAM_VALUE.RESUME_RX } {
	# Procedure called to update RESUME_RX when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.RESUME_RX { PARAM_VALUE.RESUME_RX } {
	# Procedure called to validate RESUME_RX
	return true
}

proc update_PARAM_VALUE.RESUME_TX { PARAM_VALUE.RESUME_TX } {
	# Procedure called to update RESUME_TX when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.RESUME_TX { PARAM_VALUE.RESUME_TX } {
	# Procedure called to validate RESUME_TX
	return true
}

proc update_PARAM_VALUE.SEALED_DM1_RX { PARAM_VALUE.SEALED_DM1_RX } {
	# Procedure called to update SEALED_DM1_RX when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SEALED_DM1_RX { PARAM_VALUE.SEALED_DM1_RX } {
	# Procedure called to validate SEALED_DM1_RX
	return true
}

proc update_PARAM_VALUE.SEALED_DM1_TX { PARAM_VALUE.SEALED_DM1_TX } {
	# Procedure called to update SEALED_DM1_TX when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SEALED_DM1_TX { PARAM_VALUE.SEALED_DM1_TX } {
	# Procedure called to validate SEALED_DM1_TX
	return true
}

proc update_PARAM_VALUE.SEQN_DIAG { PARAM_VALUE.SEQN_DIAG } {
	# Procedure called to update SEQN_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SEQN_DIAG { PARAM_VALUE.SEQN_DIAG } {
	# Procedure called to validate SEQN_DIAG
	return true
}

proc update_PARAM_VALUE.SLOT_DIAG { PARAM_VALUE.SLOT_DIAG } {
	# Procedure called to update SLOT_DIAG when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.SLOT_DIAG { PARAM_VALUE.SLOT_DIAG } {
	# Procedure called to validate SLOT_DIAG
	return true
}

proc update_PARAM_VALUE.STOP_VERDICT { PARAM_VALUE.STOP_VERDICT } {
	# Procedure called to update STOP_VERDICT when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.STOP_VERDICT { PARAM_VALUE.STOP_VERDICT } {
	# Procedure called to validate STOP_VERDICT
	return true
}

proc update_PARAM_VALUE.WATCHDOG_CYCLES { PARAM_VALUE.WATCHDOG_CYCLES } {
	# Procedure called to update WATCHDOG_CYCLES when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.WATCHDOG_CYCLES { PARAM_VALUE.WATCHDOG_CYCLES } {
	# Procedure called to validate WATCHDOG_CYCLES
	return true
}

proc update_PARAM_VALUE.WINDOW_RADIO { PARAM_VALUE.WINDOW_RADIO } {
	# Procedure called to update WINDOW_RADIO when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.WINDOW_RADIO { PARAM_VALUE.WINDOW_RADIO } {
	# Procedure called to validate WINDOW_RADIO
	return true
}


proc update_MODELPARAM_VALUE.C_S_AXI_DATA_WIDTH { MODELPARAM_VALUE.C_S_AXI_DATA_WIDTH PARAM_VALUE.C_S_AXI_DATA_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.C_S_AXI_DATA_WIDTH}] ${MODELPARAM_VALUE.C_S_AXI_DATA_WIDTH}
}

proc update_MODELPARAM_VALUE.C_S_AXI_ADDR_WIDTH { MODELPARAM_VALUE.C_S_AXI_ADDR_WIDTH PARAM_VALUE.C_S_AXI_ADDR_WIDTH } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.C_S_AXI_ADDR_WIDTH}] ${MODELPARAM_VALUE.C_S_AXI_ADDR_WIDTH}
}

proc update_MODELPARAM_VALUE.WATCHDOG_CYCLES { MODELPARAM_VALUE.WATCHDOG_CYCLES PARAM_VALUE.WATCHDOG_CYCLES } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.WATCHDOG_CYCLES}] ${MODELPARAM_VALUE.WATCHDOG_CYCLES}
}

proc update_MODELPARAM_VALUE.WINDOW_RADIO { MODELPARAM_VALUE.WINDOW_RADIO PARAM_VALUE.WINDOW_RADIO } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.WINDOW_RADIO}] ${MODELPARAM_VALUE.WINDOW_RADIO}
}

proc update_MODELPARAM_VALUE.ALIGN_DIAG { MODELPARAM_VALUE.ALIGN_DIAG PARAM_VALUE.ALIGN_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ALIGN_DIAG}] ${MODELPARAM_VALUE.ALIGN_DIAG}
}

proc update_MODELPARAM_VALUE.NULL_DIAG_BUILD { MODELPARAM_VALUE.NULL_DIAG_BUILD PARAM_VALUE.NULL_DIAG_BUILD } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.NULL_DIAG_BUILD}] ${MODELPARAM_VALUE.NULL_DIAG_BUILD}
}

proc update_MODELPARAM_VALUE.ARQ_DIAG { MODELPARAM_VALUE.ARQ_DIAG PARAM_VALUE.ARQ_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ARQ_DIAG}] ${MODELPARAM_VALUE.ARQ_DIAG}
}

proc update_MODELPARAM_VALUE.ID1_DIAG { MODELPARAM_VALUE.ID1_DIAG PARAM_VALUE.ID1_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.ID1_DIAG}] ${MODELPARAM_VALUE.ID1_DIAG}
}

proc update_MODELPARAM_VALUE.SLOT_DIAG { MODELPARAM_VALUE.SLOT_DIAG PARAM_VALUE.SLOT_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SLOT_DIAG}] ${MODELPARAM_VALUE.SLOT_DIAG}
}

proc update_MODELPARAM_VALUE.POLL_DIAG { MODELPARAM_VALUE.POLL_DIAG PARAM_VALUE.POLL_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.POLL_DIAG}] ${MODELPARAM_VALUE.POLL_DIAG}
}

proc update_MODELPARAM_VALUE.HISTORY_DIAG { MODELPARAM_VALUE.HISTORY_DIAG PARAM_VALUE.HISTORY_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.HISTORY_DIAG}] ${MODELPARAM_VALUE.HISTORY_DIAG}
}

proc update_MODELPARAM_VALUE.SEQN_DIAG { MODELPARAM_VALUE.SEQN_DIAG PARAM_VALUE.SEQN_DIAG } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SEQN_DIAG}] ${MODELPARAM_VALUE.SEQN_DIAG}
}

proc update_MODELPARAM_VALUE.SEALED_DM1_TX { MODELPARAM_VALUE.SEALED_DM1_TX PARAM_VALUE.SEALED_DM1_TX } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SEALED_DM1_TX}] ${MODELPARAM_VALUE.SEALED_DM1_TX}
}

proc update_MODELPARAM_VALUE.SEALED_DM1_RX { MODELPARAM_VALUE.SEALED_DM1_RX PARAM_VALUE.SEALED_DM1_RX } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.SEALED_DM1_RX}] ${MODELPARAM_VALUE.SEALED_DM1_RX}
}

proc update_MODELPARAM_VALUE.STOP_VERDICT { MODELPARAM_VALUE.STOP_VERDICT PARAM_VALUE.STOP_VERDICT } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.STOP_VERDICT}] ${MODELPARAM_VALUE.STOP_VERDICT}
}

proc update_MODELPARAM_VALUE.RESUME_RX { MODELPARAM_VALUE.RESUME_RX PARAM_VALUE.RESUME_RX } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.RESUME_RX}] ${MODELPARAM_VALUE.RESUME_RX}
}

proc update_MODELPARAM_VALUE.RESUME_TX { MODELPARAM_VALUE.RESUME_TX PARAM_VALUE.RESUME_TX } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.RESUME_TX}] ${MODELPARAM_VALUE.RESUME_TX}
}

