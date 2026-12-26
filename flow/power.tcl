# Average power of the mapped netlist with real switching activity (OpenSTA).
# Before layout: no wire capacitance and an ideal clock network, so use the
# numbers to compare the two runs, not as the power of a finished chip.
#   LIB=... SAIF=... TEST_MODE=0|1 sta -exit flow/power.tcl
read_liberty $::env(LIB)
read_verilog build/syn/soc_core.v
link_design soc_core
create_clock -name clk -period 20 [get_ports clk]
# TEST_MODE = 1 holds the clock gate open. The tool ignores the test enable of a
# clock gate unless it is a constant, so the activity file alone is not enough.
set_case_analysis $::env(TEST_MODE) [get_ports test_mode]
read_saif -scope TOP/soc_top/u_soc $::env(SAIF)
report_activity_annotation
report_power
# the clock gate and a few flops, to check the totals by hand
report_power -instances [get_cells u_cg.u_icg]
report_power -instances [lrange [all_registers -cells] 0 5]
