# Synthesis of soc_core onto SKY130 (sky130_fd_sc_hd).
#   LIB=... OUT=... SCAN=0|1 PERIOD_PS=... yosys -c flow/synth.tcl
yosys -import

proc envor {name default} { expr {[info exists ::env($name)] ? $::env($name) : $default} }
set lib    [envor LIB third_party/sky130/tt.lib]
set out    [envor OUT build/syn]
set scan   [envor SCAN 0]
set period [envor PERIOD_PS 12000]
set top    soc_core
file mkdir $out

# --- read the same file list as simulation
set fp [open rtl/soc.f]
foreach f [split [string trim [read $fp]] "\n"] { read_verilog -sv -DSKY130 $f }
close $fp
read_liberty -lib -ignore_miss_func $lib

synth -top $top -flatten
opt -purge

# --- flops. Enables become feedback muxes, because the library has no cheap
#     scan flop with an enable pin.
dfflegalize -cell {$_DFF_P_} x -cell {$_DFF_PN0_} x -cell {$_DFF_PN1_} x
if {$scan} {
  techmap -map flow/scan_map.v
} else {
  dfflibmap -liberty $lib
}

# --- combinational logic; the weakest and the delay/probe cells are avoided
set fp [open $out/abc.constr w]
puts $fp "set_driving_cell sky130_fd_sc_hd__inv_2\nset_load 17.6"
close $fp
abc -D $period -constr $out/abc.constr -liberty $lib \
    -dont_use sky130_fd_sc_hd__probe* -dont_use sky130_fd_sc_hd__lpflow* \
    -dont_use sky130_fd_sc_hd__dly* -dont_use sky130_fd_sc_hd__*_16
hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO
splitnets
opt_clean -purge
check -assert -mapped
tee -o $out/stat.txt stat -liberty $lib
write_json $out/$top.json
write_verilog -noattr -noexpr -nohex -nodec $out/$top.v
