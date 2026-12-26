# Average power of the mapped netlist with real switching activity (OpenSTA).
#   SAIF=... sta -exit flow/power.tcl
read_liberty $::env(LIB)
read_verilog build/syn/soc_core.v
link_design soc_core
create_clock -name clk -period 20 [get_ports clk]
read_saif -scope soc_top/u_soc $::env(SAIF)
report_power
