# yosys -c flow/fpga/synth_ecp5.tcl
yosys -import
set fp [open rtl/soc.f]
foreach f [split [string trim [read $fp]] "\n"] { read_verilog -sv -DFPGA $f }
close $fp
foreach f {rtl/soc/tcm_ram.sv rtl/soc/soc_top.sv rtl/soc/fpga_top.sv} { read_verilog -sv -DFPGA $f }
synth_ecp5 -top fpga_top -json build/fpga/soc.json
