# Average power of the mapped netlist with real switching activity (OpenSTA).
# Before layout: no wire capacitance and an ideal clock network, so use the
# numbers to compare the two runs, not as the power of a finished chip.
#   LIB=... SAIF=... GATED=0|1 sta -exit flow/power.tcl
#
# GATED=0 swaps the clock gate for a plain clock buffer. Holding its test enable
# high is not enough: OpenSTA derives the activity of a clock gate's output
# itself and reports less than half of the real clock rate in that case.
set fp [open build/syn/soc_core.v]; set netlist [read $fp]; close $fp
if {!$::env(GATED)} {
  set n [regsub {sky130_fd_sc_hd__sdlclkp_1 (\\u_cg\.u_icg +)\(\s*\.CLK\((\w+)\),\s*\.GATE\([^,]*\),\s*\.GCLK\((\w+)\),\s*\.SCE\([^)]*\)\s*\);} \
    $netlist {sky130_fd_sc_hd__clkbuf_16 \1(.A(\2), .X(\3));} netlist]
  if {$n != 1} { puts "ERROR: clock gate not found"; exit 1 }
}
set file /tmp/power_$::env(GATED).v
set fp [open $file w]; puts $fp $netlist; close $fp

read_liberty $::env(LIB)
read_verilog $file
link_design soc_core
create_clock -name clk -period 20 [get_ports clk]
read_saif -scope TOP/soc_top/u_soc $::env(SAIF)
report_activity_annotation
report_power
# a flop on the core clock, to check the totals by hand
report_power -instances [lrange [all_registers -cells] 0 0]
