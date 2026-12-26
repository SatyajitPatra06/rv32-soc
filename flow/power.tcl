# Average power of the mapped netlist with real switching activity (OpenSTA).
# Before layout: no wire capacitance and an ideal clock network, so use the
# numbers to compare the two runs, not as the power of a finished chip.
#   LIB=... SAIF=... sta -exit flow/power.tcl
read_liberty $::env(LIB)
read_verilog build/syn/soc_core.v
link_design soc_core
create_clock -name clk -period 20 [get_ports clk]
read_saif -scope TOP/soc_top/u_soc $::env(SAIF)
report_activity_annotation
report_power
